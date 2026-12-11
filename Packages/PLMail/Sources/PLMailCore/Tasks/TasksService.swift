import Foundation
public import JMAPKit
import OSLog
public import Observation

/// Task lists and tasks from every account that serves them (#10).
///
/// Network-backed and held in memory: loaded when the screen opens. Writes go straight to the server
/// (every write there goes through `TaskWriter`, so a change made here reaches
/// To Do or CalDAV like one made in the browser) and the answer is folded in
/// at once; a refusal is shown and the screen reloaded.
@MainActor
@Observable
public final class TasksService {
    public private(set) var lists: [AccountID: [TaskList]] = [:]
    public private(set) var entries: [TaskArrangement.Entry] = []
    /// Whether the server serves tasks at all; the sidebar row hangs off it.
    public private(set) var isAvailable = false
    public private(set) var isLoading = false
    /// The last refusal or failure, for the screen to show.
    public var failure: String?

    @ObservationIgnored private let client: JMAPClient
    @ObservationIgnored private let logger = Logger(subsystem: "de.plmail", category: "tasks")

    public init(client: JMAPClient) {
        self.client = client
    }

    /// Every list, the default first, then by order and name; each with the
    /// account it lives in.
    public var orderedLists: [(accountID: AccountID, list: TaskList)] {
        lists.flatMap { account, lists in lists.map { (accountID: account, list: $0) } }
            .sorted {
                ($0.list.isDefault ? 0 : 1, $0.list.sortOrder, $0.list.name, $0.list.id)
                    < ($1.list.isDefault ? 0 : 1, $1.list.sortOrder, $1.list.name, $1.list.id)
            }
    }

    public func sections(for view: TaskView, today: Date = .now) -> [TaskSection] {
        TaskArrangement.sections(view: view, lists: lists, entries: entries, today: today)
    }

    public func task(accountID: AccountID, id: String) -> JMAPTask? {
        entries.first { $0.accountID == accountID && $0.task.id == id }?.task
    }

    public func steps(of row: TaskRow) -> [JMAPTask] {
        entries.filter { $0.accountID == row.accountID && $0.task.parentID == row.task.id }
            .map(\.task).sorted { ($0.sortOrder, $0.title) < ($1.sortOrder, $1.title) }
    }

    // MARK: - Reading

    /// Checks the session; cheap, since the session is cached by the client.
    public func probeAvailability() async {
        guard let session = try? await client.session() else { return }
        isAvailable = session.capabilities.isTasksServed(session)
    }

    public func refresh() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let session = try await client.session()
            let accounts = session.taskAccountIDs
            isAvailable = accounts.isEmpty == false
            var newLists: [AccountID: [TaskList]] = [:]
            var newEntries: [TaskArrangement.Entry] = []
            for accountID in accounts {
                var builder = RequestBuilder(session: session)
                let listCall = builder.add(TaskListGet(accountID: accountID))
                let taskCall = builder.add(TaskGet(accountID: accountID))
                let results = try await client.send(builder)
                newLists[accountID] = try results.result(of: listCall).list
                newEntries += try results.result(of: taskCall).list.map {
                    TaskArrangement.Entry(accountID: accountID, task: $0)
                }
            }
            lists = newLists
            entries = newEntries
        } catch {
            logger.error("Tasks refresh failed: \(error, privacy: .public)")
            failure = error.localizedDescription
        }
    }

    // MARK: - Writing

    /// Ticks a task off, or opens it again. A repeating task moves on to its
    /// next date on the server, which the reload shows.
    public func setDone(_ done: Bool, accountID: AccountID, taskID: String) async {
        let progress = done ? JMAPTask.completed : JMAPTask.needsAction
        replace(accountID: accountID, taskID: taskID) {
            $0.progress = progress
            $0.progressUpdated = .now
        }
        let repeats = task(accountID: accountID, id: taskID)?.repeatFrequency != nil
        await update(accountID: accountID, taskID: taskID, ["progress": .string(progress)])
        if repeats { await refresh() }
    }

    /// Creates a task, or a step of `parentID`, in a list.
    @discardableResult
    public func create(
        title: String, accountID: AccountID, listID: String?, parentID: String? = nil,
        dueDay: Date? = nil
    ) async -> Bool {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard title.isEmpty == false else { return false }
        var fields: [String: JSONValue] = ["title": .string(title)]
        if let listID { fields["taskListIds"] = .object([listID: .bool(true)]) }
        if let parentID { fields["plmail.org:parentId"] = .string(parentID) }
        if let dueDay {
            fields["due"] = .string(TaskArrangement.localDay(dueDay, calendar: .current))
            fields["showWithoutTime"] = .bool(true)
        }
        guard let result = await set(TaskSet(accountID: accountID, create: ["new": fields])),
            let id = result.createdID("new")
        else { return false }
        entries.append(
            .init(
                accountID: accountID,
                task: JMAPTask(
                    id: id, taskListID: listID, title: title,
                    due: dueDay.map { TaskArrangement.localDay($0, calendar: .current) },
                    showWithoutTime: dueDay != nil, parentID: parentID)))
        await refresh()
        return true
    }

    /// What the editor changes. Only what differs from `original` is sent: the
    /// server treats every property named as a change.
    public struct Edit: Hashable, Sendable {
        public var title: String
        public var notes: String
        public var dueDay: Date?
        public var listID: String?

        public init(title: String, notes: String, dueDay: Date?, listID: String?) {
            self.title = title
            self.notes = notes
            self.dueDay = dueDay
            self.listID = listID
        }

        public init(_ task: JMAPTask) {
            title = task.title
            notes = task.description
            dueDay = TaskArrangement.day(of: task.due, calendar: .current)
            listID = task.taskListID
        }

        public func patch(from original: JMAPTask) -> [String: JSONValue] {
            let before = Edit(original)
            var patch: [String: JSONValue] = [:]
            let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if title != before.title, title.isEmpty == false { patch["title"] = .string(title) }
            let notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
            if notes != before.notes.trimmingCharacters(in: .whitespacesAndNewlines) {
                patch["description"] = .string(notes)
            }
            let calendar = Calendar.current
            let sameDay: Bool =
                switch (dueDay, before.dueDay) {
                case (nil, nil): true
                case (let a?, let b?): calendar.isDate(a, inSameDayAs: b)
                default: false
                }
            if sameDay == false {
                if let dueDay {
                    patch["due"] = .string(TaskArrangement.localDay(dueDay, calendar: calendar))
                    patch["showWithoutTime"] = .bool(true)
                    patch["timeZone"] = .null
                } else {
                    patch["due"] = .null
                }
            }
            if let listID, listID != before.listID {
                patch["taskListIds"] = .object([listID: .bool(true)])
            }
            return patch
        }
    }

    public func save(_ edit: Edit, accountID: AccountID, taskID: String) async {
        guard let original = task(accountID: accountID, id: taskID) else { return }
        let patch = edit.patch(from: original)
        guard patch.isEmpty == false else { return }
        await update(accountID: accountID, taskID: taskID, patch)
        await refresh()
    }

    public func delete(accountID: AccountID, taskID: String) async {
        entries.removeAll {
            $0.accountID == accountID && ($0.task.id == taskID || $0.task.parentID == taskID)
        }
        _ = await set(TaskSet(accountID: accountID, destroy: [taskID]))
    }

    private func update(accountID: AccountID, taskID: String, _ patch: [String: JSONValue]) async {
        if await set(TaskSet(accountID: accountID, update: [taskID: patch])) == nil {
            await refresh()
        }
    }

    /// Sends one `Task/set`; nil and ``failure`` set when it was refused.
    private func set(_ method: TaskSet) async -> TaskSet.Result? {
        do {
            let session = try await client.session()
            var builder = RequestBuilder(session: session)
            let call = builder.add(method)
            let result = try await client.send(builder).result(of: call)
            if let refusal = result.firstRefusal {
                failure = refusal
                return nil
            }
            return result
        } catch {
            logger.error("Task/set failed: \(error, privacy: .public)")
            failure = error.localizedDescription
            return nil
        }
    }

    private func replace(accountID: AccountID, taskID: String, _ change: (inout JMAPTask) -> Void) {
        guard
            let index = entries.firstIndex(where: {
                $0.accountID == accountID && $0.task.id == taskID
            })
        else { return }
        change(&entries[index].task)
    }
}

extension Session.Capabilities {
    fileprivate func isTasksServed(_ session: Session) -> Bool {
        session.taskAccountIDs.isEmpty == false
    }
}

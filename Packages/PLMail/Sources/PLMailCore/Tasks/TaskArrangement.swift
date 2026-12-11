import Foundation
public import JMAPKit

/// What the tasks screen shows: My Day, or one list (as Android's `TaskView`).
public enum TaskView: Hashable, Sendable {
    case myDay
    case list(accountID: AccountID, listID: String)
}

/// A task as the screen draws it, with its steps.
public struct TaskRow: Hashable, Sendable, Identifiable {
    public var accountID: AccountID
    public var task: JMAPTask
    public var steps: [JMAPTask]
    public var dueDay: DateComponents?
    public var isOverdue: Bool
    /// The list's name, in My Day only, where rows come from every list.
    public var listName: String?

    public var id: String { "\(accountID.rawValue)#\(task.id)" }
    public var stepsDone: Int { steps.filter(\.isDone).count }
}

public struct TaskSection: Hashable, Sendable, Identifiable {
    public enum Kind: String, Hashable, Sendable {
        case overdue, today, open, done
    }

    public var kind: Kind
    public var rows: [TaskRow]
    public var id: Kind { kind }
}

/// Sorts tasks into sections, the rules Android's `arrange` uses:
///
/// - **My Day**: open top-level tasks due today or earlier, starting today or
///   reminding today — Overdue first, then Today — and those finished today.
/// - **A list**: its open tasks in their order, then the finished ones,
///   latest first.
///
/// Empty sections are dropped. Steps never stand as rows of their own.
public enum TaskArrangement {
    public struct Entry: Hashable, Sendable {
        public var accountID: AccountID
        public var task: JMAPTask

        public init(accountID: AccountID, task: JMAPTask) {
            self.accountID = accountID
            self.task = task
        }
    }

    public static func sections(
        view: TaskView, lists: [AccountID: [TaskList]], entries: [Entry],
        today: Date = .now, calendar: Calendar = .current
    ) -> [TaskSection] {
        let todayDay = calendar.startOfDay(for: today)
        var steps: [String: [JMAPTask]] = [:]
        for entry in entries {
            if let parent = entry.task.parentID {
                steps["\(entry.accountID.rawValue)#\(parent)", default: []].append(entry.task)
            }
        }
        let topLevel = entries.filter { $0.task.parentID == nil }
        var names: [String: String] = [:]
        for (account, accountLists) in lists {
            for list in accountLists { names["\(account.rawValue)#\(list.id)"] = list.name }
        }

        func row(_ entry: Entry, inMyDay: Bool) -> TaskRow {
            let due = day(of: entry.task.due, calendar: calendar)
            return TaskRow(
                accountID: entry.accountID,
                task: entry.task,
                steps: (steps["\(entry.accountID.rawValue)#\(entry.task.id)"] ?? [])
                    .sorted { ($0.sortOrder, $0.title) < ($1.sortOrder, $1.title) },
                dueDay: due.map { calendar.dateComponents([.year, .month, .day], from: $0) },
                isOverdue: entry.task.isDone == false && due.map { $0 < todayDay } == true,
                listName: inMyDay
                    ? entry.task.taskListID.flatMap { names["\(entry.accountID.rawValue)#\($0)"] }
                    : nil)
        }

        func dueDate(_ row: TaskRow) -> Date? {
            row.dueDay.flatMap { calendar.date(from: $0) }
        }
        let soonestFirst: (TaskRow, TaskRow) -> Bool = { a, b in
            switch (dueDate(a), dueDate(b)) {
            case (let x?, let y?) where x != y: x < y
            case (_?, nil): true
            case (nil, _?): false
            default: a.task.title.localizedStandardCompare(b.task.title) == .orderedAscending
            }
        }
        let latestDoneFirst: (TaskRow, TaskRow) -> Bool = {
            ($0.task.progressUpdated ?? .distantPast) > ($1.task.progressUpdated ?? .distantPast)
        }

        let sections: [TaskSection]
        switch view {
        case .myDay:
            let open = topLevel.filter {
                $0.task.isDone == false && isForToday($0.task, today: todayDay, calendar: calendar)
            }
            .map { row($0, inMyDay: true) }.sorted(by: soonestFirst)
            let done = topLevel.filter {
                $0.task.isDone
                    && $0.task.progressUpdated.map { calendar.isDate($0, inSameDayAs: today) }
                        == true
            }
            .map { row($0, inMyDay: true) }.sorted(by: latestDoneFirst)
            sections = [
                TaskSection(kind: .overdue, rows: open.filter(\.isOverdue)),
                TaskSection(kind: .today, rows: open.filter { $0.isOverdue == false }),
                TaskSection(kind: .done, rows: done),
            ]
        case .list(let accountID, let listID):
            let inList = topLevel.filter {
                $0.accountID == accountID && $0.task.taskListID == listID
            }
            sections = [
                TaskSection(
                    kind: .open,
                    rows: inList.filter { $0.task.isDone == false }
                        .sorted {
                            ($0.task.sortOrder, $0.task.title) < ($1.task.sortOrder, $1.task.title)
                        }
                        .map { row($0, inMyDay: false) }),
                TaskSection(
                    kind: .done,
                    rows: inList.filter(\.task.isDone).map { row($0, inMyDay: false) }
                        .sorted(by: latestDoneFirst)),
            ]
        }
        return sections.filter { $0.rows.isEmpty == false }
    }

    private static func isForToday(_ task: JMAPTask, today: Date, calendar: Calendar) -> Bool {
        if let due = day(of: task.due, calendar: calendar), due <= today { return true }
        if let start = day(of: task.start, calendar: calendar), start == today { return true }
        if let remind = task.remindAt, calendar.isDate(remind, inSameDayAs: today) { return true }
        return false
    }

    /// The day of a JSCalendar LocalDateTime, read as local wall time.
    public static func day(of local: String?, calendar: Calendar) -> Date? {
        guard let local, local.count >= 10 else { return nil }
        let parts = local.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// A LocalDateTime for a day without a time.
    public static func localDay(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02dT00:00:00", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}

import Foundation

// Tasks over `urn:ietf:params:jmap:tasks` (draft-ietf-jmap-tasks-07), in the
// shape plMail serves (#870, pl_mail_ios#10). Each list lives in its owner's
// account, as a calendar does: lists made in plMail in `local`, a Microsoft To
// Do list in its mail account's. A step is a Task with `plmail.org:parentId`;
// My Day is a view the client draws from `due` and `start`.

/// One task list.
public struct TaskList: Hashable, Sendable, Decodable, Identifiable {
    public var id: String
    public var name: String
    public var color: String?
    public var sortOrder: Int
    /// Where a task created without a list lands.
    public var isDefault: Bool
    public var mayWrite: Bool
    public var mayDelete: Bool
    /// A remote (To Do, CalDAV) stands behind it and owns its name.
    public var isSynced: Bool

    public init(
        id: String, name: String, color: String? = nil, sortOrder: Int = 0,
        isDefault: Bool = false, mayWrite: Bool = true, mayDelete: Bool = false,
        isSynced: Bool = false
    ) {
        self.id = id
        self.name = name
        self.color = color
        self.sortOrder = sortOrder
        self.isDefault = isDefault
        self.mayWrite = mayWrite
        self.mayDelete = mayDelete
        self.isSynced = isSynced
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, color, sortOrder, isDefault, myRights
        case isSynced = "plmail.org:isSynced"
    }

    private struct Rights: Decodable {
        var mayWrite: Bool?
        var mayDelete: Bool?
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        color = try c.decodeIfPresent(String.self, forKey: .color)
        sortOrder = try c.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
        isDefault = try c.decodeIfPresent(Bool.self, forKey: .isDefault) ?? false
        let rights = try c.decodeIfPresent(Rights.self, forKey: .myRights)
        mayWrite = rights?.mayWrite ?? false
        mayDelete = rights?.mayDelete ?? false
        isSynced = try c.decodeIfPresent(Bool.self, forKey: .isSynced) ?? false
    }
}

/// One task, or one step of a task.
///
/// Named for JMAP so it cannot be confused with Swift's `Task`.
public struct JMAPTask: Hashable, Sendable, Decodable, Identifiable {
    public static let needsAction = "needs-action"
    public static let inProcess = "in-process"
    public static let completed = "completed"
    public static let cancelled = "cancelled"

    public var id: String
    public var taskListID: String?
    public var title: String
    public var description: String
    /// A JSCalendar LocalDateTime, `2026-12-11T00:00:00`.
    public var start: String?
    public var due: String?
    public var timeZone: String?
    /// A day without a time: `due` is midnight and only its date counts.
    public var showWithoutTime: Bool
    public var progress: String
    /// When it was finished, for the Done section's order.
    public var progressUpdated: Date?
    public var priority: Int
    public var sortOrder: Int
    /// The repeat frequency (`daily` … `yearly`), "custom" for anything
    /// richer, nil for a task that does not repeat.
    public var repeatFrequency: String?
    /// The earliest absolute alert, as the reminder.
    public var remindAt: Date?
    /// The task this is a step of.
    public var parentID: String?

    public var isDone: Bool { progress == Self.completed || progress == Self.cancelled }

    public init(
        id: String, taskListID: String?, title: String, description: String = "",
        start: String? = nil, due: String? = nil, timeZone: String? = nil,
        showWithoutTime: Bool = false, progress: String = JMAPTask.needsAction,
        progressUpdated: Date? = nil, priority: Int = 0, sortOrder: Int = 0,
        repeatFrequency: String? = nil, remindAt: Date? = nil, parentID: String? = nil
    ) {
        self.id = id
        self.taskListID = taskListID
        self.title = title
        self.description = description
        self.start = start
        self.due = due
        self.timeZone = timeZone
        self.showWithoutTime = showWithoutTime
        self.progress = progress
        self.progressUpdated = progressUpdated
        self.priority = priority
        self.sortOrder = sortOrder
        self.repeatFrequency = repeatFrequency
        self.remindAt = remindAt
        self.parentID = parentID
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, description, start, due, timeZone, showWithoutTime, progress
        case progressUpdated, priority, sortOrder, recurrenceRule, alerts
        case taskListIDs = "taskListIds"
        case parentID = "plmail.org:parentId"
        case rawRule = "plmail.org:rrule"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        let lists = try c.decodeIfPresent([String: Bool].self, forKey: .taskListIDs) ?? [:]
        taskListID = lists.filter(\.value).keys.sorted().first
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        start = try c.decodeIfPresent(String.self, forKey: .start)
        due = try c.decodeIfPresent(String.self, forKey: .due)
        timeZone = try c.decodeIfPresent(String.self, forKey: .timeZone)
        showWithoutTime = try c.decodeIfPresent(Bool.self, forKey: .showWithoutTime) ?? false
        progress = try c.decodeIfPresent(String.self, forKey: .progress) ?? Self.needsAction
        progressUpdated = (try c.decodeIfPresent(String.self, forKey: .progressUpdated))
            .flatMap { try? Date($0, strategy: .iso8601) }
        priority = try c.decodeIfPresent(Int.self, forKey: .priority) ?? 0
        sortOrder = try c.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
        parentID = try c.decodeIfPresent(String.self, forKey: .parentID)

        let rule = try c.decodeIfPresent(JSONValue.self, forKey: .recurrenceRule)
        let raw = try c.decodeIfPresent(String.self, forKey: .rawRule)
        repeatFrequency = Self.frequency(of: rule, raw: raw)

        let alerts = try c.decodeIfPresent(JSONValue.self, forKey: .alerts)
        remindAt = Self.earliestAlert(alerts)
    }

    static func frequency(of rule: JSONValue?, raw: String?) -> String? {
        guard case .object(let fields)? = rule else { return raw == nil ? nil : "custom" }
        let plain = fields.keys.allSatisfy { $0 == "@type" || $0 == "frequency" }
        if plain, case .string(let frequency)? = fields["frequency"],
            ["daily", "weekly", "monthly", "yearly"].contains(frequency)
        {
            return frequency
        }
        return "custom"
    }

    static func earliestAlert(_ alerts: JSONValue?) -> Date? {
        guard case .object(let byID)? = alerts else { return nil }
        return byID.values.compactMap { alert -> Date? in
            guard case .object(let fields) = alert, case .object(let trigger)? = fields["trigger"],
                case .string(let when)? = trigger["when"]
            else { return nil }
            return try? Date(when, strategy: .iso8601)
        }.min()
    }
}

/// `TaskList/get`, every list.
public struct TaskListGet: JMAPMethod {
    public static let name = "TaskList/get"
    public static let capability = Capability.tasks

    public struct Arguments: Encodable, Sendable {
        public var accountID: AccountID
        private enum CodingKeys: String, CodingKey { case accountID = "accountId" }
    }

    public typealias Result = GetResult<TaskList>
    public var arguments: Arguments

    public init(accountID: AccountID) { arguments = Arguments(accountID: accountID) }
}

/// `Task/get`, every task and step of the account.
public struct TaskGet: JMAPMethod {
    public static let name = "Task/get"
    public static let capability = Capability.tasks

    public struct Arguments: Encodable, Sendable {
        public var accountID: AccountID
        public var ids: [String]?
        private enum CodingKeys: String, CodingKey {
            case accountID = "accountId"
            case ids
        }
    }

    public typealias Result = GetResult<JMAPTask>
    public var arguments: Arguments

    public init(accountID: AccountID, ids: [String]? = nil) {
        arguments = Arguments(accountID: accountID, ids: ids)
    }
}

/// `Task/set`. Creations and patches are plain JSON objects: the draft's
/// properties are few, and a patch must name only what changed.
public struct TaskSet: JMAPMethod {
    public static let name = "Task/set"
    public static let capability = Capability.tasks

    public struct Arguments: Encodable, Sendable {
        public var accountID: AccountID
        public var create: [String: [String: JSONValue]]?
        public var update: [String: [String: JSONValue]]?
        public var destroy: [String]?
        private enum CodingKeys: String, CodingKey {
            case accountID = "accountId"
            case create, update, destroy
        }
    }

    public struct Result: Decodable, Sendable {
        public var created: [String: JSONValue]?
        public var updated: [String: JSONValue?]?
        public var destroyed: [String]?
        public var notCreated: [String: JSONValue]?
        public var notUpdated: [String: JSONValue]?
        public var notDestroyed: [String: JSONValue]?

        /// The first refusal's description, or its type.
        public var firstRefusal: String? {
            let all = [notCreated, notUpdated, notDestroyed].compactMap { $0 }.flatMap(\.values)
            for refusal in all {
                guard case .object(let fields) = refusal else { continue }
                if case .string(let text)? = fields["description"] { return text }
                if case .string(let type)? = fields["type"] { return type }
            }
            return nil
        }

        /// The server id a creation got.
        public func createdID(_ creationID: String) -> String? {
            guard case .object(let fields)? = created?[creationID],
                case .string(let id)? = fields["id"]
            else { return nil }
            return id
        }
    }

    public var arguments: Arguments

    public init(
        accountID: AccountID, create: [String: [String: JSONValue]]? = nil,
        update: [String: [String: JSONValue]]? = nil, destroy: [String]? = nil
    ) {
        arguments = Arguments(
            accountID: accountID, create: create, update: update, destroy: destroy)
    }
}

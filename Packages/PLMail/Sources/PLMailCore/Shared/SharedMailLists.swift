import Foundation
import JMAPKit

/// The lists a home-screen widget can show, with the first rows of each (#29).
///
/// Beside ``SharedMailState`` and for the reasons given there: the widget is a
/// process of its own, on the system's schedule, and gets what the app last
/// knew rather than a way into the database or to the server.
public struct SharedMailLists: Codable, Equatable, Sendable {
    /// In the order the choice offers them.
    public var lists: [SharedMailList]
    public var updatedAt: Date

    public init(lists: [SharedMailList], updatedAt: Date = .now) {
        self.lists = lists
        self.updatedAt = updatedAt
    }

    /// The list a widget was set to, or the inbox where it was set to none or
    /// to one that has gone since. The whole inbox and not its first tab: that
    /// is the list the app opens on, so the one there is always mail to show
    /// of.
    public func list(_ id: String?) -> SharedMailList? {
        lists.first { $0.id == id } ?? lists.first { $0.group == .inboxes } ?? lists.first
    }
}

public struct SharedMailList: Codable, Equatable, Sendable, Identifiable {
    /// What the choice is divided into.
    public enum Group: String, Codable, Sendable, CaseIterable {
        case tabs, inboxes, folders

        public var title: LocalizedStringResource {
            switch self {
            case .tabs: .core("Inbox tabs")
            case .inboxes: .core("Whole inboxes")
            case .folders: .core("Folders and labels")
            }
        }
    }

    /// The ``FeedID`` it stands for: it outlives the label's name and counts.
    public var id: String
    public var group: Group
    public var name: String
    /// What tells it from another of the same name: the inbox a tab is in, the
    /// labels above a nested one.
    public var detail: String?
    public var symbolName: String
    public var unread: Int
    /// Nil until the app has loaded the list once, which is not the same as a
    /// list with nothing in it.
    public var rows: [SharedMailRow]?

    public init(
        feed: FeedID, group: Group, name: String, detail: String? = nil, symbolName: String,
        unread: Int = 0, rows: [SharedMailRow]? = nil
    ) {
        id = feed.rawValue
        self.group = group
        self.name = name
        self.detail = detail
        self.symbolName = symbolName
        self.unread = unread
        self.rows = rows
    }
}

extension SharedMailList {
    /// What the gallery and the loading state draw.
    public static var example: SharedMailList {
        SharedMailList(
            feed: .unified(.inbox), group: .inboxes, name: MailboxRole.inbox.displayName,
            symbolName: "tray", unread: 2,
            rows: [("Ada Lovelace", true), ("Grace Hopper", true), ("Alan Turing", false)]
                .enumerated().map { index, sender in
                    SharedMailRow(
                        accountKey: "", threadID: "\(index)", emailID: "\(index)",
                        sender: sender.0, subject: "plMail", snippet: "",
                        receivedAt: .now.addingTimeInterval(-3600 * Double(index + 1)),
                        isUnread: sender.1)
                })
    }
}

public struct SharedMailRow: Codable, Equatable, Sendable, Identifiable {
    public var accountKey: String
    public var threadID: String
    public var emailID: String
    public var sender: String
    public var subject: String
    public var snippet: String
    public var receivedAt: Date
    public var isUnread: Bool

    public var id: String { "\(accountKey)#\(emailID)" }

    public init(
        accountKey: String, threadID: String, emailID: String, sender: String, subject: String,
        snippet: String, receivedAt: Date, isUnread: Bool
    ) {
        self.accountKey = accountKey
        self.threadID = threadID
        self.emailID = emailID
        self.sender = sender
        self.subject = subject
        self.snippet = snippet
        self.receivedAt = receivedAt
        self.isUnread = isUnread
    }
}

// MARK: - The app group

extension SharedMailStore {
    /// The mail widget's kind. It keeps the name it had as a plain counter, so
    /// one already on a home screen stays there.
    public static let widgetKind = "de.plmail.unread"

    /// More than a large widget shows.
    public static let rowsPerList = 8

    private static let listsKey = "sharedMailLists"
    private static let shownKey = "sharedMailListsShown"
    /// A widget asks at least every quarter of an hour; one that has not for
    /// two days was taken off the home screen.
    private static let shownFor: TimeInterval = 2 * 24 * 60 * 60

    nonisolated(unsafe) private static let group =
        UserDefaults(suiteName: suiteName) ?? .standard

    public static func write(_ lists: SharedMailLists) {
        guard let data = try? JSONEncoder().encode(lists) else { return }

        group.set(data, forKey: listsKey)
    }

    public static func readLists() -> SharedMailLists? {
        group.data(forKey: listsKey)
            .flatMap { try? JSONDecoder().decode(SharedMailLists.self, from: $0) }
    }

    /// Said by a widget as it draws: this is the list it shows. It is how the
    /// app learns which lists to keep loaded, since a list nobody has opened
    /// in the app has no rows to hand over.
    public static func noteShown(_ id: String, at now: Date = .now) {
        var shown = group.dictionary(forKey: shownKey) as? [String: Double] ?? [:]
        shown[id] = now.timeIntervalSince1970
        group.set(shown.filter { isRecent($0.value, at: now) }, forKey: shownKey)
    }

    /// The lists widgets show, as they last said.
    public static func shownFeeds(at now: Date = .now) -> [FeedID] {
        let shown = group.dictionary(forKey: shownKey) as? [String: Double] ?? [:]
        return shown.filter { isRecent($0.value, at: now) }.keys.sorted()
            .compactMap(FeedID.init(rawValue:))
    }

    private static func isRecent(_ time: Double, at now: Date) -> Bool {
        now.timeIntervalSince1970 - time < shownFor
    }

    /// At sign-out: the numbers and the mail were that account's, and would
    /// stay on the home screen of whoever holds the device next.
    public static func forgetEverything() {
        for key in [key, listsKey, shownKey] { group.removeObject(forKey: key) }
    }
}

// MARK: - Links back into the app

/// Where a tap on the widget goes. A link, because a widget has nothing else
/// to hand the app.
public enum WidgetLink: Equatable, Sendable {
    case list(FeedID)
    case thread(accountKey: String, threadID: String)
    case compose

    public var url: URL? {
        var parts = URLComponents()
        parts.scheme = "plmail"
        switch self {
        case .list(let feed):
            parts.host = "list"
            parts.queryItems = [URLQueryItem(name: "id", value: feed.rawValue)]
        case .thread(let accountKey, let threadID):
            parts.host = "thread"
            parts.queryItems = [
                URLQueryItem(name: "account", value: accountKey),
                URLQueryItem(name: "id", value: threadID),
            ]
        case .compose:
            parts.host = "compose"
        }
        return parts.url
    }

    /// Nil for anything else under the scheme, a pairing link included. Any
    /// app can open these, so they only ever show something: no link sends,
    /// deletes or fills anything in.
    public init?(url: URL) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            parts.scheme?.lowercased() == "plmail"
        else { return nil }
        let value: (String) -> String? = { name in
            parts.queryItems?.first { $0.name == name }?.value
        }

        switch parts.host {
        case "list":
            guard let feed = value("id").flatMap(FeedID.init(rawValue:)), feed.isSearch == false
            else { return nil }
            self = .list(feed)
        case "thread":
            guard let account = value("account"), let id = value("id") else { return nil }
            self = .thread(accountKey: account, threadID: id)
        case "compose":
            self = .compose
        default:
            return nil
        }
    }

    public var request: IntentRouter.Request {
        switch self {
        case .list(let feed): .list(feed)
        case .thread(let accountKey, let threadID):
            .thread(accountKey: accountKey, threadID: threadID)
        case .compose: .compose(recipient: nil, subject: nil)
        }
    }
}

// MARK: - What is on offer

/// Everything the choice is made from, as the sidebar has it.
struct WidgetListSource {
    var accounts: [AccountSnapshot] = []
    var mailboxes: [MailboxSnapshot] = []
    /// The user's unified inboxes with the accounts each lists; empty where
    /// there is only the one.
    var inboxes: [(inbox: UnifiedInbox, accountKeys: Set<String>)] = []
    /// The accounts the single Inbox covers.
    var mainInboxAccountKeys: Set<String> = []
    /// Empty where the inbox is not split.
    var tabs: [MessageCategory] = []
    /// Unread conversations by tab and account.
    var unreadByTab: [MessageCategory: [String: Int]] = [:]

    /// The lists in the order of the sidebar: the inbox's tabs, the whole
    /// inboxes, then folders and labels.
    func lists() -> [SharedMailList] {
        tabLists() + inboxLists() + folderLists() + labelLists()
    }

    /// Each inbox, or the one there is.
    private var together: [(feed: FeedID, name: String, symbol: String, keys: Set<String>)] {
        guard inboxes.isEmpty == false else {
            let role = MailboxRole.inbox
            return [(.unified(role), role.displayName, role.symbolName, mainInboxAccountKeys)]
        }
        return inboxes.map { inbox, keys in
            (
                .unifiedInbox(inbox.id), inbox.displayName, inbox.isOther ? "tray.2" : "tray",
                keys
            )
        }
    }

    private func tabLists() -> [SharedMailList] {
        together.flatMap { inbox in
            tabs.map { tab in
                SharedMailList(
                    feed: inbox.feed.narrowed(to: tab), group: .tabs, name: tab.displayName,
                    detail: inboxes.isEmpty ? nil : inbox.name, symbolName: tab.symbolName,
                    unread: unreadByTab[tab, default: [:]]
                        .filter { inbox.keys.contains($0.key) }.values.reduce(0, +))
            }
        }
    }

    private func inboxLists() -> [SharedMailList] {
        let own = accounts.filter(\.isPersonal)
        // One account's own inbox is the Inbox. A shared mailbox's never is.
        let single = accounts.filter { $0.isPersonal == false || own.count > 1 }

        return together.map { inbox in
            SharedMailList(
                feed: inbox.feed, group: .inboxes, name: inbox.name, symbolName: inbox.symbol,
                unread: unread { $0.role == .inbox && inbox.keys.contains($0.accountKey) })
        }
            + single.compactMap { account in
                guard
                    let box = mailboxes.first(where: {
                        $0.accountKey == account.accountKey && $0.role == .inbox
                    })
                else { return nil }
                return SharedMailList(
                    feed: .mailbox(accountKey: account.accountKey, mailboxID: box.mailboxID),
                    group: .inboxes, name: account.displayName,
                    detail: MailboxRole.inbox.displayName, symbolName: "tray",
                    unread: box.unreadThreads)
            }
    }

    private var ownKeys: Set<String> { Set(accounts.filter(\.isPersonal).map(\.accountKey)) }

    private func folderLists() -> [SharedMailList] {
        var present = Set(mailboxes.compactMap(\.role))
        // Starred is a flag with no mailbox behind it (#28).
        if present.contains(.inbox) { present.insert(.flagged) }

        return [MailboxRole.flagged, .snoozed, .drafts, .sent, .archive, .junk, .trash]
            .filter(present.contains)
            .map { role in
                SharedMailList(
                    feed: .unified(role), group: .folders, name: role.displayName,
                    symbolName: role.symbolName,
                    // A draft is not mail that arrived; its number would read
                    // as six new messages.
                    unread: role == .drafts
                        ? 0 : unread { $0.role == role && ownKeys.contains($0.accountKey) })
            }
    }

    private func labelLists() -> [SharedMailList] {
        let mine = mailboxes.filter {
            $0.role == nil && $0.labelID != nil && ownKeys.contains($0.accountKey)
        }
        return Dictionary(grouping: mine) { $0.labelID ?? LabelID("") }
            .compactMap { label, boxes in
                guard let first = boxes.first else { return nil }
                return SharedMailList(
                    feed: .unifiedLabel(label), group: .folders, name: first.name,
                    detail: parents(of: first), symbolName: "tag",
                    unread: boxes.reduce(0) { $0 + $1.unreadThreads })
            }
            .sorted {
                let order = $0.name.localizedStandardCompare($1.name)
                return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
            }
    }

    private func unread(in isCounted: (MailboxSnapshot) -> Bool) -> Int {
        mailboxes.filter(isCounted).reduce(0) { $0 + $1.unreadThreads }
    }

    private func parents(of box: MailboxSnapshot) -> String? {
        var names: [String] = []
        var next = box.parentID
        // Bounded: a cycle in what the server sent must not hang the app.
        while let id = next, names.count < 10,
            let parent = mailboxes.first(where: {
                $0.accountKey == box.accountKey && $0.mailboxID == id
            })
        {
            names.insert(parent.name, at: 0)
            next = parent.parentID
        }
        return names.isEmpty ? nil : names.joined(separator: " / ")
    }
}

extension UnifiedInbox {
    /// What the user called it, or the app's own word.
    public var displayName: String {
        if let name, name.isEmpty == false { return name }
        return isOther
            ? String(localized: "Other", bundle: .module) : MailboxRole.inbox.displayName
    }
}

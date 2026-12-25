import Foundation
public import JMAPKit
import Observation

/// What opens in place of a conversation that has just left its list.
public enum AutoAdvance: String, Sendable {
    case list, next, previous

    /// The list where nothing is set, or something this version does not know.
    init(wire: String?) { self = wire.flatMap(Self.init(rawValue:)) ?? .list }

    /// Which row of a list opens as the one at `index` leaves it; nil for the
    /// list itself, which is also what the last row gives for the next.
    public func index(from index: Int, count: Int) -> Int? {
        switch self {
        case .list: nil
        case .next: index + 1 < count ? index + 1 : nil
        case .previous: index > 0 ? index - 1 : nil
        }
    }
}

/// The rest of Settings, kept on the server so the web and every app agree
/// (pl_mail#1119). Changes are shown at once and taken back if refused.
///
/// The few the app applies itself are mirrored to the device as well, so
/// they hold before the first answer and offline: the conversation order and
/// the mark-read delay. Conversation view and labels by account come back
/// through the session (``MailSyncService/adoptListLayout()``).
@MainActor
@Observable
public final class ServerPreferences {
    public private(set) var current: Preferences?
    public private(set) var capability = PreferencesCapability()
    public private(set) var isAvailable = false
    public private(set) var failure: String?
    /// Bumped on every adopted change, so the swipe mirror (in the UI layer)
    /// knows when to look again.
    public private(set) var revision = 0

    /// What opens once the open conversation has left its list.
    public private(set) var autoAdvance = AutoAdvance.list
    /// The folders the person keeps behind "More" in the sidebar.
    public private(set) var foldersBehindMore: Set<MailboxRole> = []

    @ObservationIgnored private let client: JMAPClient
    @ObservationIgnored private let defaults: UserDefaults

    /// Where the reader finds the mark-read delay: seconds, -1 for never.
    public static let markReadKey = "plmail.reading.markReadAfter"
    /// Where the composer finds the two writing choices (pl_mail#1128).
    public static let forwardFoldedKey = "plmail.compose.forwardQuoteFolded"
    public static let holdSendKey = "plmail.compose.holdSend"
    /// Where the reader finds which of the two answers comes first.
    public static let replyAllFirstKey = "plmail.reading.replyAllFirst"
    /// Where the composer finds how long a send is held for Undo.
    public static let undoSendKey = "plmail.compose.undoSendSeconds"
    /// Kept here so the sidebar does not rearrange itself after every launch.
    static let autoAdvanceKey = "plmail.reading.autoAdvance"
    static let behindMoreKey = "plmail.sidebar.behindMore"

    /// How long the server holds a send so it can be called back (#26), as
    /// the person set it; nil when they switched it off. Ten seconds until the
    /// server has said, which is its own default.
    public static func undoSendHold(defaults: UserDefaults = .standard) -> Int? {
        let seconds = defaults.object(forKey: undoSendKey) as? Int ?? Preferences().undoSendSeconds

        return seconds > 0 ? seconds : nil
    }

    /// Whether a forward opens with its original folded; folded until said.
    public static func forwardQuoteFolded(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: forwardFoldedKey) as? Bool ?? true
    }

    /// Whether Send waits until the server has the message.
    public static func holdsSend(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: holdSendKey)
    }

    public init(client: JMAPClient, defaults: UserDefaults = .standard) {
        self.client = client
        self.defaults = defaults
        autoAdvance = AutoAdvance(wire: defaults.string(forKey: Self.autoAdvanceKey))
        foldersBehindMore = Set(
            (defaults.stringArray(forKey: Self.behindMoreKey) ?? []).compactMap(Self.role))
    }

    /// The delay the reader waits before marking a message read; nil never.
    public static func markReadDelay(defaults: UserDefaults = .standard) -> Int? {
        guard let stored = defaults.object(forKey: markReadKey) as? Int else { return 0 }
        return stored < 0 ? nil : stored
    }

    public func refresh() async {
        guard let session = try? await client.session() else { return }
        guard let advertised = session.capabilities.preferences else {
            isAvailable = false
            return
        }
        isAvailable = true
        capability = advertised
        await refreshDescribed(session: session)
        var builder = RequestBuilder(session: session)
        let get = builder.add(PreferencesGet())
        guard let fetched = try? await client.send(builder).result(of: get).list.first else {
            return
        }
        adopt(fetched)
    }

    /// The settings only `UserSettings/get` has (#36), so nothing is known of
    /// them on a server older than v0.6.0 and the app keeps its own ways. A
    /// failure leaves everything as it was read last.
    private func refreshDescribed(session: Session) async {
        guard session.capabilities.userSettings != nil else {
            adopt(described: [:])
            return
        }
        var builder = RequestBuilder(session: session)
        let get = builder.add(UserSettingsGet(ids: Self.describedIDs))
        guard let list = try? await client.send(builder).result(of: get).list else { return }

        var values: [String: JSONValue] = [:]
        for setting in list { values[setting.id] = setting.value }
        adopt(described: values)
    }

    private static let morePrefix = "sidebarMore."
    /// The rows the web can put behind "More", less Unread, which the app has
    /// no row for.
    private static let folders = [
        "starred", "sent", "drafts", "snoozed", "archive", "spam", "trash",
    ]
    static let describedIDs = ["autoAdvance", "clock"] + folders.map { morePrefix + $0 }

    /// The web's name for a sidebar row, as the role it stands for.
    private static func role(ofFolder name: String) -> MailboxRole? {
        switch name {
        case "starred": .flagged
        case "sent": .sent
        case "drafts": .drafts
        case "snoozed": .snoozed
        case "archive": .archive
        case "spam": .junk
        case "trash": .trash
        default: nil
        }
    }

    func adopt(described values: [String: JSONValue]) {
        let advance = values["autoAdvance"]?.stringValue
        autoAdvance = AutoAdvance(wire: advance)
        defaults.set(advance, forKey: Self.autoAdvanceKey)

        let behind = Self.folders.filter { values[Self.morePrefix + $0] == .bool(true) }
        foldersBehindMore = Set(behind.compactMap(Self.role))
        defaults.set(behind, forKey: Self.behindMoreKey)

        AppClock.shared.adopt(values["clock"]?.stringValue, defaults: defaults)
    }

    /// Changes some preferences; returns whether the server took them.
    @discardableResult
    public func update(_ change: (inout Preferences) -> Void) async -> Bool {
        guard let before = current else { return false }
        var after = before
        change(&after)
        let patch = Self.patch(from: before, to: after)
        guard patch.isEmpty == false else { return true }
        adopt(after)
        do {
            var builder = RequestBuilder(session: try await client.session())
            let set = builder.add(PreferencesSet(patch))
            if let refusal = try await client.send(builder).result(of: set).notUpdated?.values.first
            {
                throw TemplateRefusal(description: refusal.description ?? refusal.type)
            }
            failure = nil
            return true
        } catch {
            adopt(before)
            failure = error.localizedDescription
            return false
        }
    }

    private func adopt(_ preferences: Preferences) {
        current = preferences
        revision += 1
        defaults.set(preferences.newestFirst, forKey: ConversationOrder.storageKey)
        defaults.set(preferences.markReadAfter ?? -1, forKey: Self.markReadKey)
        defaults.set(preferences.forwardQuoteFolded, forKey: Self.forwardFoldedKey)
        defaults.set(preferences.sendFeedback == "hold", forKey: Self.holdSendKey)
        defaults.set(preferences.replyAllByDefault, forKey: Self.replyAllFirstKey)
        defaults.set(preferences.undoSendSeconds, forKey: Self.undoSendKey)
        EncryptionRules(preferences).keep(in: defaults)
    }

    /// The properties that differ, in the server's spelling.
    nonisolated static func patch(
        from before: Preferences, to after: Preferences
    ) -> [String: JSONValue] {
        var patch: [String: JSONValue] = [:]
        func text(_ value: String?) -> JSONValue { value.map(JSONValue.string) ?? .null }
        func number(_ value: Int?) -> JSONValue { value.map(JSONValue.int) ?? .null }
        func put<T: Equatable>(
            _ key: String, _ path: KeyPath<Preferences, T>, _ encode: (T) -> JSONValue
        ) {
            if before[keyPath: path] != after[keyPath: path] {
                patch[key] = encode(after[keyPath: path])
            }
        }
        put("firstName", \.firstName) { .string($0) }
        put("lastName", \.lastName) { .string($0) }
        put("jobTitle", \.jobTitle, text)
        put("phone", \.phone, text)
        put("timeZone", \.timeZone, text)
        put("locale", \.locale, text)
        put("markReadAfter", \.markReadAfter, number)
        put("swipeLeft", \.swipeLeft) { .string($0) }
        put("swipeRight", \.swipeRight) { .string($0) }
        put("searchSort", \.searchSort) { .string($0) }
        put("pinDurationDays", \.pinDurationDays, number)
        put("pinReminderAt", \.pinReminderAt) { .int($0) }
        put("undoSendSeconds", \.undoSendSeconds) { .int($0) }
        put("tabSorting", \.tabSorting) { .string($0) }
        put("assistantAboutMe", \.assistantAboutMe) { .string($0) }
        put("assistantInstructions", \.assistantInstructions) { .string($0) }
        put("assistantReplyContext", \.assistantReplyContext) { .string($0) }
        put("assistantTranslateInto", \.assistantTranslateInto, text)
        put("sendFeedback", \.sendFeedback) { .string($0) }
        let look = after.messageList.filter { before.messageList[$0.key] != $0.value }
        if look.isEmpty == false { patch["messageList"] = .object(look) }
        // Only the switches that moved: the server takes any subset.
        let features = after.assistantFeatures.filter {
            before.assistantFeatures[$0.key] != $0.value
        }
        if features.isEmpty == false {
            patch["assistantFeatures"] = .object(features.mapValues(JSONValue.bool))
        }
        let switches: [(String, KeyPath<Preferences, Bool>)] = [
            ("conversationView", \.conversationView), ("newestFirst", \.newestFirst),
            ("deleteNowButtons", \.deleteNowButtons), ("accountInboxTabs", \.accountInboxTabs),
            ("labelsByAccount", \.labelsByAccount), ("foldersInLabels", \.foldersInLabels),
            ("pinKeepOnMove", \.pinKeepOnMove), ("notificationContent", \.notificationContent),
            ("protectSubject", \.protectSubject), ("autocryptHeader", \.autocryptHeader),
            ("attachPublicKey", \.attachPublicKey), ("signPlainMail", \.signPlainMail),
            ("blockPartialEncryption", \.blockPartialEncryption),
            ("lookUpKeyServers", \.lookUpKeyServers),
            ("publishLibravatar", \.publishLibravatar), ("inboxTabs", \.inboxTabs),
            ("tabSortingOverridesProvider", \.tabSortingOverridesProvider),
            ("forwardQuoteFolded", \.forwardQuoteFolded),
            ("replyAllByDefault", \.replyAllByDefault),
        ]
        for (key, path) in switches { put(key, path) { .bool($0) } }
        return patch
    }
}

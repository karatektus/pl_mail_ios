public import Foundation
public import JMAPKit
import OSLog
public import Observation

/// Who else is in an open conversation of a shared mailbox, whose it is, and
/// who wrote what in it (pl_mail#1052, #1051, #1070).
///
/// One for the whole app, because the reader and the composer over it are in
/// the same conversation at once and the server hears one answer: writing a
/// reply beats reading.
@MainActor
@Observable
public final class ConversationTeam {
    private struct Conversation: Hashable {
        var accountKey: String
        var threadID: String
    }

    /// How often the server wants to hear that somebody is still here. It
    /// believes a beat for 25 seconds.
    public static let beat: Duration = .seconds(10)

    private var others: [Conversation: [ThreadPresence]] = [:]
    /// Whom an open conversation is given to, by the last beat or by an
    /// assignment on its way; the store's word before either.
    private var assignees: [Conversation: String?] = [:]

    @ObservationIgnored private var holds:
        [Conversation: [(id: UUID, state: ThreadPresence.State)]] =
            [:]
    @ObservationIgnored private var assigning: Set<Conversation> = []
    /// The last thing said to the server. Everything queues behind it, or a
    /// slow "reading" could land after the "left" that followed it.
    @ObservationIgnored private var last: Task<Void, Never>?
    @ObservationIgnored private let client: JMAPClient
    @ObservationIgnored private let store: SyncStore
    @ObservationIgnored private let interval: Duration
    @ObservationIgnored private let logger = Logger(subsystem: "de.plmail", category: "team")

    public init(client: JMAPClient, store: SyncStore, interval: Duration = beat) {
        self.client = client
        self.store = store
        self.interval = interval
    }

    // MARK: - Presence

    /// The others who have it open, as of the last beat.
    public func others(accountKey: String, threadID: String) -> [ThreadPresence] {
        others[Conversation(accountKey: accountKey, threadID: threadID)] ?? []
    }

    /// Says the user is in a conversation and learns who else is, every beat
    /// until the surrounding task is cancelled, and then says they left.
    ///
    /// Does nothing on a mailbox nobody else can open.
    ///
    /// - Parameters:
    ///   - accountKey: The mailbox.
    ///   - threadID: The conversation.
    ///   - state: What the user is doing in it.
    public func hold(
        accountKey: String, threadID: String, as state: ThreadPresence.State
    ) async {
        guard let account = await account(accountKey), account.hasTeam,
            Task.isCancelled == false
        else { return }

        let key = Conversation(accountKey: accountKey, threadID: threadID)
        let id = UUID()
        holds[key, default: []].append((id, state))
        await say(key, accountID: account.accountID)

        while Task.isCancelled == false {
            try? await Task.sleep(for: interval)
            // One beat per conversation, not one per screen that is in it: the
            // composer over the reader would double what the server hears.
            guard Task.isCancelled == false, holds[key]?.first?.id == id else { continue }
            await say(key, accountID: account.accountID)
        }

        holds[key]?.removeAll { $0.id == id }
        if holds[key]?.isEmpty == true {
            holds[key] = nil
            // Nobody is known to be here once nothing asks.
            others[key] = nil
            assignees[key] = nil
        }
        // Queued rather than awaited: this task is cancelled, and a request
        // sent from it would be too.
        enqueue { await self.send(key, accountID: account.accountID) }
    }

    private func say(_ key: Conversation, accountID: AccountID) async {
        await enqueue { await self.send(key, accountID: accountID) }.value
    }

    @discardableResult
    private func enqueue(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let previous = last
        let task = Task {
            await previous?.value
            await work()
        }
        last = task
        return task
    }

    /// One beat: says what the user is doing by now, and reads the answer.
    private func send(_ key: Conversation, accountID: AccountID) async {
        let states = holds[key]?.map(\.state) ?? []
        let state: ThreadPresence.State? =
            states.contains(.replying) ? .replying : states.isEmpty ? nil : .reading
        let thread = ThreadID(key.threadID)

        do {
            var builder = RequestBuilder(session: try await client.session())
            _ = builder.add(ThreadSet(accountID: accountID, update: [thread: .present(state)]))
            // Presence is not part of the Thread state, so nothing announces
            // it: it is read at the beat.
            let get =
                state == nil
                ? nil : builder.add(ThreadGet(accountID: accountID, ids: .value([thread])))
            let results = try await client.send(builder)

            guard let get, holds[key] != nil,
                let answer = try results.result(of: get).list.first
            else { return }

            let named = answer.presence.filter { $0.name.isEmpty == false }
            if others[key] != named { others[key] = named }

            // An assignment being sent is newer than what this beat read.
            guard assigning.contains(key) == false else { return }
            if assignees[key] != .some(answer.assigneeID) { assignees[key] = answer.assigneeID }
            try await store.setAssignee(
                answer.assigneeID, threadID: key.threadID, accountKey: key.accountKey)
        } catch {
            // The next beat says it again, and missing one is not worth a word
            // to somebody reading their mail.
            logger.debug("Beat failed: \(error, privacy: .public)")
        }
    }

    // MARK: - Assignment

    /// Whom an open conversation is given to.
    ///
    /// - Parameters:
    ///   - accountKey: The mailbox.
    ///   - threadID: The conversation.
    ///   - stored: What the store says, for before the first beat.
    /// - Returns: A user id, or nil for nobody.
    public func assigneeID(accountKey: String, threadID: String, stored: String?) -> String? {
        assignees[Conversation(accountKey: accountKey, threadID: threadID)] ?? stored
    }

    /// Gives a conversation to somebody on the mailbox, or to nobody.
    ///
    /// - Parameters:
    ///   - threadID: The conversation.
    ///   - personID: Whom to give it to, or nil for nobody.
    ///   - accountKey: The mailbox.
    /// - Returns: Whether the server took it. When not, it is back with whom
    ///   it was.
    public func assign(
        _ threadID: String, to personID: String?, accountKey: String
    ) async -> Bool {
        guard let account = await account(accountKey) else { return false }
        let key = Conversation(accountKey: accountKey, threadID: threadID)
        let stored = try? await store.assigneeID(threadID: threadID, accountKey: accountKey)
        let previous = assignees[key] ?? stored

        assigning.insert(key)
        await show(personID, in: key)

        var isTaken = false
        await enqueue {
            isTaken = await self.sendAssignment(personID, key: key, accountID: account.accountID)
            if isTaken == false { await self.show(previous, in: key) }
            self.assigning.remove(key)
            // Closed meanwhile: from here the store speaks for it.
            if self.holds[key] == nil { self.assignees[key] = nil }
        }.value

        return isTaken
    }

    private func show(_ personID: String?, in key: Conversation) async {
        assignees[key] = .some(personID)
        try? await store.setAssignee(
            personID, threadID: key.threadID, accountKey: key.accountKey)
    }

    private func sendAssignment(
        _ personID: String?, key: Conversation, accountID: AccountID
    ) async -> Bool {
        do {
            var builder = RequestBuilder(session: try await client.session())
            let call = builder.add(
                ThreadSet(
                    accountID: accountID,
                    update: [ThreadID(key.threadID): .assigned(to: personID)]))
            let results = try await client.send(builder)

            if let failure = results.failure(of: call) { throw failure }

            return try results.result(of: call).notUpdated?.isEmpty ?? true
        } catch {
            logger.error("Assignment failed: \(error, privacy: .public)")
            return false
        }
    }

    // MARK: - Who wrote it

    /// Which of the mailbox's people wrote these messages, by email id. Empty
    /// where there is no team, and when it could not be asked.
    public func writers(of emailIDs: [String], accountKey: String) async -> [String: EmailWriters] {
        guard emailIDs.isEmpty == false, let account = await account(accountKey),
            account.people.isEmpty == false
        else { return [:] }

        var found: [String: EmailWriters] = [:]

        for start in stride(from: 0, to: emailIDs.count, by: 100) {
            let slice = emailIDs[start..<min(start + 100, emailIDs.count)]
            do {
                var builder = RequestBuilder(session: try await client.session())
                let get = builder.add(
                    EmailGet(
                        accountID: account.accountID, ids: .value(slice.map { EmailID($0) }),
                        properties: ["id", "writers"]))
                for email in try await client.send(builder).result(of: get).list {
                    found[email.id.rawValue] = email.writers
                }
            } catch {
                logger.debug("Writers unknown: \(error, privacy: .public)")
            }
        }

        return found
    }

    private func account(_ accountKey: String) async -> AccountSnapshot? {
        try? await store.accounts().first { $0.accountKey == accountKey }
    }
}

/// Whom a shared mailbox's conversation is given to, and to whom it can be.
public struct ConversationAssignment: Hashable, Sendable {
    public var assigneeID: String?
    /// Nil when it is given to nobody, or to somebody the mailbox no longer
    /// names.
    public var name: String?
    /// Given to somebody who can no longer answer from here, so it needs
    /// somebody else.
    public var isLost: Bool
    /// Whom the user can give it to; empty when they may not.
    public var choices: [Teammate]

    /// Nil where there is nothing to say: no names, or nobody assigned and no
    /// right to change that.
    public init?(account: AccountSnapshot, assigneeID: String?) {
        guard account.people.isEmpty == false else { return nil }

        choices = account.maySend ? account.people.filter(\.mayBeAssigned) : []
        guard assigneeID != nil || choices.isEmpty == false else { return nil }

        let person = account.people.first { $0.id == assigneeID }
        self.assigneeID = assigneeID
        name = person.map(\.name)
        isLost = assigneeID != nil && person?.mayBeAssigned != true
    }
}

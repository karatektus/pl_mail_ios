import Foundation
import SwiftData
import JMAPKit
import JMAPTestSupport
import Testing

@testable import PLMailCore

/// Gmail reactions (#18, pl_mail#1151): what the phone keeps of them, and
/// that a reaction is drawn under its email rather than as a message.
@Suite("Reactions")
struct ReactionsTests {
    private func makeStore() -> SyncStore {
        SyncStore(modelContainer: MailStack.makeContainer(inMemory: true))
    }

    @Test("the reaction properties are read off Email/get")
    func decodes() throws {
        let json = """
            {"id": "9", "reaction": null, "reactionTo": null, "canReact": true,
             "reactions": [{"emoji": "👍", "count": 2, "people": ["Elena"], "mine": true}]}
            """
        let email = try JSONDecoder().decode(Email.self, from: Data(json.utf8))

        #expect(email.canReact == true)
        #expect(email.reactions == [ReactionChip(emoji: "👍", count: 2, people: ["Elena"], mine: true)])
    }

    @Test("Email/react sends the account, the email and the emoji")
    func encodes() throws {
        let data = try JSONEncoder().encode(
            EmailReact(accountID: AccountID("13"), emailID: EmailID("9"), emoji: "🎉").arguments)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: String]

        #expect(object == ["accountId": "13", "emailId": "9", "emoji": "🎉"])
        #expect(EmailReact.capability.rawValue == "urn:plmail:params:jmap:reactions")
        #expect(EmailGet.listRowProperties.contains("canReact"))
    }

    @Test("a reaction is hidden from its conversation, its chips shown on the target")
    func hidesReaction() async throws {
        var target = Email(id: EmailID("e1"))
        target.threadID = ThreadID("t1")
        target.receivedAt = UTCDate(Date(timeIntervalSince1970: 1))
        target.canReact = true
        target.reactions = [ReactionChip(emoji: "❤️", count: 1, people: ["Elena"])]

        var reaction = Email(id: EmailID("e2"))
        reaction.threadID = ThreadID("t1")
        reaction.receivedAt = UTCDate(Date(timeIntervalSince1970: 2))
        reaction.canReact = false
        reaction.reaction = "❤️"
        reaction.reactionTo = EmailID("e1")

        let store = makeStore()
        try await store.upsert(
            emails: [target, reaction],
            threads: [MailThread(id: ThreadID("t1"), emailIDs: [EmailID("e1"), EmailID("e2")])],
            accountKey: "srv/1", emailState: nil)

        let messages = try await store.messages(threadID: "t1", accountKey: "srv/1")
        #expect(messages.map(\.emailID) == ["e1"])
        #expect(messages.first?.reactions.first?.emoji == "❤️")
        #expect(messages.first?.canReact == true)

        try await store.setReactions(
            [ReactionChip(emoji: "❤️", count: 2, people: ["Elena"], mine: true)],
            canReact: true, emailID: "e1", accountKey: "srv/1")

        let after = try await store.messages(threadID: "t1", accountKey: "srv/1")
        #expect(after.first?.reactions.first?.mine == true)
    }

    @Test("a narrowed fetch without the reaction properties keeps what is stored")
    func narrowedFetchKeeps() async throws {
        var target = Email(id: EmailID("e1"))
        target.threadID = ThreadID("t1")
        target.canReact = true
        target.reactions = [ReactionChip(emoji: "👍", count: 1)]

        let store = makeStore()
        try await store.upsert(
            emails: [target], threads: [MailThread(id: ThreadID("t1"), emailIDs: [EmailID("e1")])],
            accountKey: "srv/1", emailState: nil)

        var narrowed = Email(id: EmailID("e1"))
        narrowed.keywords = [.seen]
        try await store.upsert(emails: [narrowed], threads: [], accountKey: "srv/1", emailState: nil)

        let messages = try await store.messages(threadID: "t1", accountKey: "srv/1")
        #expect(messages.first?.reactions.count == 1)
    }

    @Test("a reaction is neither the row's snippet and sender nor counted")
    func rowIgnoresReaction() async throws {
        var target = Email(id: EmailID("e1"))
        target.threadID = ThreadID("t1")
        target.receivedAt = UTCDate(Date(timeIntervalSince1970: 1))
        target.preview = "Booked. See you at ten."
        target.from = [EmailAddress(name: "Ada", email: "ada@example.com")]
        target.canReact = true

        var reaction = Email(id: EmailID("e2"))
        reaction.threadID = ThreadID("t1")
        reaction.receivedAt = UTCDate(Date(timeIntervalSince1970: 2))
        reaction.preview = "👍 Elena reacted with 👍"
        reaction.from = [EmailAddress(name: "Elena", email: "elena@example.com")]
        reaction.canReact = false
        reaction.reaction = "👍"
        reaction.reactionTo = EmailID("e1")

        let container = MailStack.makeContainer(inMemory: true)
        let store = SyncStore(modelContainer: container)
        try await store.upsert(
            emails: [target, reaction],
            threads: [MailThread(id: ThreadID("t1"), emailIDs: [EmailID("e1"), EmailID("e2")])],
            accountKey: "srv/1", emailState: nil)
        try await store.refreshParticipants(threadID: "t1", accountKey: "srv/1")

        let rows = try ModelContext(container).fetch(FetchDescriptor<StoredThread>())
        #expect(rows.count == 1)
        #expect(rows.first?.snippet == "Booked. See you at ten.")
        #expect(rows.first?.participantsSummary == "Ada")
        #expect(rows.first?.messageCount == 1)
        #expect(rows.first?.newestEmailID == "e1")
    }

    @Test("a row summarised from a reaction is taken back by the next sync")
    func staleRowHeals() async throws {
        var reaction = Email(id: EmailID("e2"))
        reaction.threadID = ThreadID("t1")
        reaction.receivedAt = UTCDate(Date(timeIntervalSince1970: 2))
        reaction.preview = "👍 Elena reacted with 👍"

        let container = MailStack.makeContainer(inMemory: true)
        let store = SyncStore(modelContainer: container)
        // As an older build stored it: without the reaction properties.
        try await store.upsert(
            emails: [reaction],
            threads: [MailThread(id: ThreadID("t1"), emailIDs: [EmailID("e2")])],
            accountKey: "srv/1", emailState: nil)

        var target = Email(id: EmailID("e1"))
        target.threadID = ThreadID("t1")
        target.receivedAt = UTCDate(Date(timeIntervalSince1970: 1))
        target.preview = "Booked. See you at ten."
        target.canReact = true
        reaction.canReact = false
        reaction.reaction = "👍"
        reaction.reactionTo = EmailID("e1")
        try await store.upsert(
            emails: [reaction, target],
            threads: [MailThread(id: ThreadID("t1"), emailIDs: [EmailID("e1"), EmailID("e2")])],
            accountKey: "srv/1", emailState: nil)

        let row = try ModelContext(container).fetch(FetchDescriptor<StoredThread>()).first
        #expect(row?.snippet == "Booked. See you at ten.")
        #expect(row?.newestEmailID == "e1")
    }

    // MARK: - Undo (#19, pl_mail#1155)

    private func client(_ answer: @escaping @Sendable (String) -> String) -> JMAPClient {
        let transport = MockTransport { request in
            if request.url?.path.hasSuffix("/.well-known/jmap") == true {
                return (ReactionSession.json, MockTransport.response(for: request))
            }
            let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            return (Data(answer(body).utf8), MockTransport.response(for: request))
        }
        return JMAPClient(
            discoveryURL: URL(string: "https://fake.test/.well-known/jmap")!,
            credential: .appPassword("plmail_" + String(repeating: "a", count: 64)),
            transport: transport)
    }

    private static let sent = """
        {"methodResponses": [
          ["Email/react", {"accountId": "1", "emailId": "r1", "undoWindow": 8000, "newState": "s2"}, "c0"],
          ["Email/get", {"accountId": "1", "state": "s2", "list": [
            {"id": "e1", "canReact": true, "reactions": [{"emoji": "🎉", "count": 1, "people": [], "mine": true}]}
          ], "notFound": []}, "c1"]
        ], "sessionState": "x"}
        """

    @Test("a sent reaction offers Undo, which takes it back")
    @MainActor
    func undoTakesItBack() async throws {
        let store = makeStore()
        let requests = Box()
        let actions = MailActions(
            client: client { body in
                requests.append(body)
                if body.contains("Email/unreact") {
                    return """
                        {"methodResponses": [
                          ["Email/unreact", {"accountId": "1", "emailId": "r1", "newState": "s3"}, "c0"],
                          ["Email/get", {"accountId": "1", "state": "s3", "list": [
                            {"id": "e1", "canReact": true, "reactions": []}], "notFound": []}, "c1"]
                        ], "sessionState": "x"}
                        """
                }
                return Self.sent
            }, store: store)

        var redrawn = false
        let ok = await actions.react(
            "🎉", emailID: EmailID("e1"), accountKey: "srv/1", accountID: AccountID("1"),
            onUndone: { redrawn = true })

        #expect(ok)
        #expect(actions.pending?.message == "Reaction sent")

        await actions.undo()

        #expect(redrawn)
        #expect(actions.failure == nil)
        #expect(requests.values.last?.contains(#""emailId":"r1""#) == true)
    }

    @Test("Undo after the send says it is too late")
    @MainActor
    func undoTooLate() async throws {
        let actions = MailActions(
            client: client { body in
                if body.contains("Email/unreact") {
                    return """
                        {"methodResponses": [
                          ["error", {"type": "cannotUnsend", "description": "The reaction has already been sent."}, "c0"],
                          ["Email/get", {"accountId": "1", "state": "s3", "list": [], "notFound": []}, "c1"]
                        ], "sessionState": "x"}
                        """
                }
                return Self.sent
            }, store: makeStore())

        var redrawn = false
        _ = await actions.react(
            "🎉", emailID: EmailID("e1"), accountKey: "srv/1", accountID: AccountID("1"),
            onUndone: { redrawn = true })
        await actions.undo()

        #expect(redrawn == false)
        #expect(actions.failure == "Too late: the reaction has been sent.")
    }

    @Test("a server without a window offers no Undo")
    @MainActor
    func noWindowNoUndo() async throws {
        let actions = MailActions(
            client: client { _ in Self.sent.replacingOccurrences(of: #""undoWindow": 8000, "#, with: "") },
            store: makeStore())

        _ = await actions.react(
            "🎉", emailID: EmailID("e1"), accountKey: "srv/1", accountID: AccountID("1"))

        #expect(actions.pending == nil)
    }
}

private final class Box: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []
    var values: [String] { lock.withLock { stored } }
    func append(_ value: String) { lock.withLock { stored.append(value) } }
}

private enum ReactionSession {
    static let json = Data(
        """
        {
          "capabilities": {
            "urn:ietf:params:jmap:core": {
              "maxSizeUpload": 50000000, "maxConcurrentUpload": 4,
              "maxSizeRequestObject": 10000000, "maxConcurrentRequests": 4,
              "maxCallsInRequest": 32, "maxObjectsInGet": 500,
              "maxObjectsInSet": 500, "collationAlgorithms": []
            },
            "urn:ietf:params:jmap:mail": {},
            "urn:plmail:params:jmap:reactions": { "sendReactions": true }
          },
          "accounts": {
            "1": {
              "name": "account-1@example.test",
              "isPersonal": true,
              "isReadOnly": false,
              "accountCapabilities": { "urn:ietf:params:jmap:mail": {} }
            }
          },
          "primaryAccounts": { "urn:ietf:params:jmap:mail": "1" },
          "username": "fake@example.test",
          "apiUrl": "https://fake.test/jmap/api",
          "downloadUrl": "https://fake.test/jmap/download/{accountId}/{blobId}/{name}",
          "uploadUrl": "https://fake.test/jmap/upload/{accountId}",
          "eventSourceUrl": "https://fake.test/jmap/eventsource",
          "state": "1"
        }
        """.utf8)
}

import Foundation
import JMAPKit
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
}

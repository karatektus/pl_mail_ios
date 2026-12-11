import Foundation
import JMAPKit
import Testing

@testable import PLMailCore

/// The store with conversation view off (pl_mail#615): rows are keyed by
/// email, each email is projected by its own mailboxes, and an action on one
/// email takes only that email's row away.
@Suite("One row per email")
struct OneRowPerEmailStoreTests {
    private let account = "srv/1"
    private let inbox = FeedID.unified(.inbox).rawValue

    private func makeStore() async throws -> SyncStore {
        let store = SyncStore(modelContainer: MailStack.makeContainer(inMemory: true))
        var inboxBox = Mailbox(id: MailboxID("70"))
        inboxBox.name = "Inbox"
        inboxBox.role = .inbox
        var sent = Mailbox(id: MailboxID("72"))
        sent.name = "Sent"
        sent.role = .sent
        try await store.replaceMailboxes(
            [inboxBox, sent], accountKey: account, state: StateToken(rawValue: "1"))

        var first = Email(id: EmailID("e1"))
        first.threadID = ThreadID("t1")
        first.receivedAt = UTCDate(Date(timeIntervalSince1970: 1_700_000_000))
        first.mailboxIDs = JMAPIDSet([MailboxID("70")])
        var reply = Email(id: EmailID("e2"))
        reply.threadID = ThreadID("t1")
        reply.receivedAt = UTCDate(Date(timeIntervalSince1970: 1_700_000_100))
        reply.mailboxIDs = JMAPIDSet([MailboxID("72")])
        try await store.upsert(
            emails: [first, reply],
            threads: [MailThread(id: ThreadID("t1"), emailIDs: [EmailID("e1"), EmailID("e2")])],
            accountKey: account, emailState: nil)
        return store
    }

    @Test("Switching drops the stored lists, once")
    func switching() async throws {
        let store = try await makeStore()
        try await store.appendFeedRows(
            [FeedRow(threadID: "t1", emailID: "e2", sortDate: .now)],
            feedID: inbox, accountKey: account, cursor: FeedCursorSnapshot())
        #expect(try await store.setListsEmails(true))
        #expect(try await store.feedRows(feedID: inbox).isEmpty)
        #expect(try await store.setListsEmails(true) == false)
    }

    @Test("Two emails of one conversation are two rows; one goes alone")
    func rowsPerEmail() async throws {
        let store = try await makeStore()
        try await store.setListsEmails(true)
        try await store.appendFeedRows(
            [
                FeedRow(threadID: "t1", emailID: "e2", sortDate: Date(timeIntervalSince1970: 2)),
                FeedRow(threadID: "t1", emailID: "e1", sortDate: Date(timeIntervalSince1970: 1)),
            ],
            feedID: inbox, accountKey: account, cursor: FeedCursorSnapshot())
        #expect(try await store.feedRows(feedID: inbox).map(\.emailID) == ["e2", "e1"])

        try await store.removeFromFeeds("t1", accountKey: account, emailIDs: ["e1"])
        #expect(try await store.feedRows(feedID: inbox).map(\.emailID) == ["e2"])
    }

    @Test("Each email is projected by its own mailboxes")
    func projections() async throws {
        let store = try await makeStore()
        try await store.setListsEmails(true)
        let projections = try await store.threadProjections(threadIDs: ["t1"], accountKey: account)
        let byEmail = Dictionary(uniqueKeysWithValues: projections.map { ($0.newestEmailID, $0) })
        #expect(byEmail["e1"]?.mailboxIDs == ["70"])
        #expect(byEmail["e2"]?.mailboxIDs == ["72"])
    }

    @Test("Conversation rows are untouched by an email-scoped removal")
    func conversationMode() async throws {
        let store = try await makeStore()
        try await store.appendFeedRows(
            [FeedRow(threadID: "t1", emailID: "e2", sortDate: .now)],
            feedID: inbox, accountKey: account, cursor: FeedCursorSnapshot())
        try await store.removeFromFeeds("t1", accountKey: account, emailIDs: ["e1", "e2"])
        #expect(try await store.feedRows(feedID: inbox).isEmpty)
    }
}

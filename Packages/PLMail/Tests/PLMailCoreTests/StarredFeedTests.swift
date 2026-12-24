import Foundation
import JMAPKit
import Testing

@testable import PLMailCore

/// Starred is a list with no mailbox behind it (#28), so its rows follow the
/// flag itself.
@Suite("Starred")
struct StarredFeedTests {
    private let account = "nas.local/1"
    private let feed = FeedID.unified(.flagged).rawValue

    private func store(opened: Bool = true) async throws -> SyncStore {
        let store = SyncStore(modelContainer: MailStack.makeContainer(inMemory: true))
        var bin = Mailbox(id: MailboxID("bin"))
        bin.name = "Trash"
        bin.role = .trash
        _ = try await store.replaceMailboxes(
            [bin], accountKey: account, state: StateToken(rawValue: "1"))
        try await store.upsert(
            emails: try [
                email("e1", thread: "t1", mailbox: "in"), email("e2", thread: "t2", mailbox: "bin"),
            ],
            threads: try ["1", "2"].map {
                try JSONDecoder().decode(
                    MailThread.self, from: Data(#"{"id":"t\#($0)","emailIds":["e\#($0)"]}"#.utf8))
            }, accountKey: account, emailState: nil)

        if opened {
            try await store.appendFeedRows(
                [], feedID: feed, accountKey: account,
                cursor: FeedCursorSnapshot(isExhausted: true))
        }

        return store
    }

    private func email(_ id: String, thread: String, mailbox: String) throws -> Email {
        try JSONDecoder().decode(
            Email.self,
            from: Data(
                #"""
                {"id":"\#(id)","threadId":"\#(thread)","mailboxIds":{"\#(mailbox)":true},
                 "keywords":{},"receivedAt":"2026-12-01T10:00:00Z"}
                """#.utf8))
    }

    @Test("A star puts mail in the list at once, and taking it off takes it out")
    func followsTheFlag() async throws {
        let store = try await store()

        try await store.setFlagged(true, emailIDs: ["e1"], accountKey: account)
        #expect(try await store.feedRows(feedID: feed).map(\.threadID) == ["t1"])

        try await store.setFlagged(false, emailIDs: ["e1"], accountKey: account)
        #expect(try await store.feedRows(feedID: feed).isEmpty)
    }

    @Test("Mail in the bin is not listed")
    func leavesOutTheBin() async throws {
        let store = try await store()
        try await store.setFlagged(true, emailIDs: ["e2"], accountKey: account)
        #expect(try await store.feedRows(feedID: feed).isEmpty)
    }

    @Test("A list never opened gets no lone row")
    func waitsForTheFirstPage() async throws {
        let store = try await store(opened: false)
        try await store.setFlagged(true, emailIDs: ["e1"], accountKey: account)
        #expect(try await store.feedRows(feedID: feed).isEmpty)
    }

    @Test("A star on a message the page did not store still marks the conversation")
    func starOnAnOlderMessage() async throws {
        let store = try await store()
        var older = try email("old", thread: "t3", mailbox: "in")
        older.keywords = [.flagged]
        let newest = try email("new", thread: "t3", mailbox: "in")
        let thread = try JSONDecoder().decode(
            MailThread.self, from: Data(#"{"id":"t3","emailIds":["old","new"]}"#.utf8))

        try await store.upsert(
            emails: [newest], threads: [thread], members: [older, newest], accountKey: account,
            emailState: nil)
        try await store.reconcileStarred(threadIDs: ["t3"], accountKey: account)
        #expect(try await store.feedRows(feedID: feed).map(\.threadID) == ["t3"])

        older.keywords = [.seen]
        try await store.upsert(
            emails: [newest], threads: [thread], members: [older, newest], accountKey: account,
            emailState: nil)
        try await store.reconcileStarred(threadIDs: ["t3"], accountKey: account)
        #expect(try await store.feedRows(feedID: feed).isEmpty)
    }
}

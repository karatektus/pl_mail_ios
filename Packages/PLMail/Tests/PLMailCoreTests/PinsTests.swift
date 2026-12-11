import Foundation
import JMAPKit
import Testing

@testable import PLMailCore

/// A conversation is pinned when any of its emails carries `$pinned`
/// (CLIENT_DEVELOPMENT.md, "Pins"), and the pin can sit on any email of it.
@Suite("Pins")
struct PinsTests {
    private func makeStore() -> SyncStore {
        SyncStore(modelContainer: MailStack.makeContainer(inMemory: true))
    }

    private func email(_ id: String, pinned: Bool, at seconds: TimeInterval) -> Email {
        var email = Email(id: EmailID(id))
        email.threadID = ThreadID("t1")
        email.receivedAt = UTCDate(Date(timeIntervalSince1970: seconds))
        email.keywords = pinned ? [.pinned] : [.seen]
        return email
    }

    @Test("a pin on an older email still pins the conversation")
    func olderEmailPins() async throws {
        let store = makeStore()
        try await store.upsert(
            emails: [email("e1", pinned: true, at: 1), email("e2", pinned: false, at: 2)],
            threads: [MailThread(id: ThreadID("t1"), emailIDs: [EmailID("e1"), EmailID("e2")])],
            accountKey: "srv/1", emailState: nil)

        #expect(try await store.isPinned(threadID: "t1", accountKey: "srv/1"))
    }

    @Test("clearing the pin on every email unpins, and a later sync can pin again")
    func unpinAndRepin() async throws {
        let store = makeStore()
        try await store.upsert(
            emails: [email("e1", pinned: true, at: 1), email("e2", pinned: true, at: 2)],
            threads: [MailThread(id: ThreadID("t1"), emailIDs: [EmailID("e1"), EmailID("e2")])],
            accountKey: "srv/1", emailState: nil)

        try await store.setPinned(false, emailIDs: ["e1", "e2"], accountKey: "srv/1")
        #expect(try await store.isPinned(threadID: "t1", accountKey: "srv/1") == false)

        try await store.upsert(
            emails: [email("e2", pinned: true, at: 2)], threads: [], accountKey: "srv/1",
            emailState: nil)
        #expect(try await store.isPinned(threadID: "t1", accountKey: "srv/1"))
    }

    @Test("the reminder asks only once the user is at their count")
    func reminder() {
        #expect(Session.PinsCapabilities(reminderAt: 0, pinnedCount: 40).asksBeforePinning == false)
        #expect(Session.PinsCapabilities(reminderAt: 3, pinnedCount: 2).asksBeforePinning == false)
        #expect(Session.PinsCapabilities(reminderAt: 3, pinnedCount: 3).asksBeforePinning)
    }

    @Test("$pinned is a keyword this client may send")
    func keyword() {
        #expect(Keyword(rawValue: "$pinned") == .pinned)
        #expect(Keyword.pinned.isSupported)
    }
}

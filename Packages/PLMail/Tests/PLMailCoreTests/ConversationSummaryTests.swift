import Foundation
import JMAPKit
import SwiftData
import Testing

@testable import PLMailCore

/// What a row says about a conversation it holds only one message of (#24).
@Suite("Conversation summary") struct ConversationSummaryTests {
    private let accountKey = "srv/1"

    @Test("a conversation is listed under the subject it started with")
    func firstSubject() async throws {
        let (store, container) = makeStore()
        let page = [email("e3", at: 3, subject: "Re: Lunch", from: "Bo")]

        try await store.upsert(
            emails: page, threads: [thread("e1", "e2", "e3")],
            members: [
                email("e2", at: 2, subject: "Re: Lunch", from: "Me"),
                email("e1", at: 1, subject: "Lunch", from: "Ada"),
                email("e3", at: 3, subject: "Re: Lunch", from: "Bo"),
            ],
            accountKey: accountKey, emailState: nil)

        let row = try #require(try row(in: container))
        #expect(row.subject == "Lunch")
        #expect(row.participantsSummary == "Ada, Me, Bo")
        // The avatar is the newest writer's, so its initials have to be too.
        #expect(row.latestSender == "Bo")
        #expect(row.participantsAddress == "bo@example.com")
    }

    @Test("a page that knows only the newest reply does not rename the conversation")
    func partialKnowledgeLoses() async throws {
        let (store, container) = makeStore()
        let first = email("e1", at: 1, subject: "Lunch", from: "Ada")

        try await store.upsert(
            emails: [first], threads: [thread("e1")], members: [first],
            accountKey: accountKey, emailState: nil)
        // The members call was refused, and the message in between is unknown.
        try await store.upsert(
            emails: [email("e3", at: 3, subject: "Re: Lunch", from: "Bo")],
            threads: [thread("e1", "e2", "e3")],
            accountKey: accountKey, emailState: nil)

        let row = try #require(try row(in: container))
        #expect(row.subject == "Lunch")
        #expect(row.latestSender == "Bo")
    }

    @Test("a member is read for the row and never stored as a message")
    func membersAreNotCached() async throws {
        let (store, _) = makeStore()
        let newest = email("e2", at: 2, subject: "Re: Lunch", from: "Bo")

        try await store.upsert(
            emails: [newest], threads: [thread("e1", "e2")],
            members: [email("e1", at: 1, subject: "Lunch", from: "Ada"), newest],
            accountKey: accountKey, emailState: nil)

        #expect(try await store.message(emailID: "e1", accountKey: accountKey) == nil)
    }

    @Test("one person who spells their name two ways is one participant")
    func oneNamePerAddress() async throws {
        let (store, container) = makeStore()
        var again = email("e2", at: 2, subject: "Re: Lunch", from: "Ada")
        again.from = [EmailAddress(name: "Ada L.", email: "ADA@example.com")]

        try await store.upsert(
            emails: [again], threads: [thread("e1", "e2")],
            members: [email("e1", at: 1, subject: "Lunch", from: "Ada"), again],
            accountKey: accountKey, emailState: nil)

        #expect(try row(in: container)?.participantsSummary == "Ada")
    }

    // MARK: - Fixtures

    private func makeStore() -> (SyncStore, ModelContainer) {
        let container = MailStack.makeContainer(inMemory: true)
        return (SyncStore(modelContainer: container), container)
    }

    private func thread(_ ids: String...) -> MailThread {
        MailThread(id: ThreadID("t1"), emailIDs: ids.map { EmailID($0) })
    }

    private func email(
        _ id: String, at seconds: TimeInterval, subject: String, from name: String
    ) -> Email {
        var email = Email(id: EmailID(id))
        email.threadID = ThreadID("t1")
        email.receivedAt = UTCDate(Date(timeIntervalSince1970: seconds))
        email.subject = subject
        email.from = [EmailAddress(name: name, email: "\(name.lowercased())@example.com")]
        return email
    }

    private func row(in container: ModelContainer) throws -> StoredThread? {
        try ModelContext(container).fetch(FetchDescriptor<StoredThread>()).first
    }
}

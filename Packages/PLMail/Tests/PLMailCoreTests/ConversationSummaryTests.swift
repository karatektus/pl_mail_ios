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

    // MARK: - Drafts

    @Test("a draft anywhere in the conversation marks its row, not only as the newest message")
    func olderDraftMarks() async throws {
        let (store, container) = makeStore()
        let newest = email("e3", at: 3, subject: "Re: Lunch", from: "Bo")

        try await store.upsert(
            emails: [newest], threads: [thread("e1", "e2", "e3")],
            members: [
                email("e1", at: 1, subject: "Lunch", from: "Ada"),
                email("e2", at: 2, subject: "Re: Lunch", from: "Me", isDraft: true), newest,
            ],
            accountKey: accountKey, emailState: nil)

        let row = try #require(try row(in: container))
        #expect(row.hasDraft)
        #expect(row.isDraft == false)
    }

    @Test("a draft in Trash marks nothing and leaves the conversation")
    func binnedDraft() async throws {
        let (store, container) = makeStore()
        try await seedMailboxes(store)
        let answered = email("e1", at: 1, subject: "Lunch", from: "Ada")
        let draft = email("e2", at: 2, subject: "Re: Lunch", from: "Me", isDraft: true)

        try await store.upsert(
            emails: [answered, draft], threads: [thread("e1", "e2")], members: [answered, draft],
            accountKey: accountKey, emailState: nil)
        #expect(try row(in: container)?.hasDraft == true)
        #expect(try row(in: container)?.snippet == "e2 says")

        try await store.discardDraft(emailID: "e2", accountKey: accountKey)

        let row = try #require(try row(in: container))
        #expect(row.hasDraft == false)
        #expect(row.isDraft == false)
        #expect(row.snippet == "e1 says")
        #expect(row.latestSender == "Ada")
        #expect(
            try await store.messages(threadID: "t1", accountKey: accountKey).map(\.emailID)
                == ["e1"])
    }

    @Test("a conversation that is only a discarded draft still opens from Trash")
    func onlyADiscardedDraft() async throws {
        let (store, _) = makeStore()
        try await seedMailboxes(store)
        let draft = email("e1", at: 1, subject: "Never mind", from: "Me", isDraft: true)

        try await store.upsert(
            emails: [draft], threads: [thread("e1")], members: [draft],
            accountKey: accountKey, emailState: nil)
        try await store.discardDraft(emailID: "e1", accountKey: accountKey)

        #expect(
            try await store.messages(threadID: "t1", accountKey: accountKey).map(\.emailID)
                == ["e1"])
    }

    @Test("a row knows the files' names once their messages are here, oldest first")
    func fileNames() async throws {
        let (store, container) = makeStore()
        var first = email("e1", at: 1, subject: "Plans", from: "Ada")
        first.hasAttachment = true
        var second = email("e2", at: 2, subject: "Re: Plans", from: "Bo")
        second.hasAttachment = true
        second.keywords = KeywordSet([.answered])

        try await store.upsert(
            emails: [first, second], threads: [thread("e1", "e2")],
            accountKey: accountKey, emailState: nil)
        var row = try #require(try row(in: container))
        #expect(row.attachmentNames.isEmpty)
        #expect(row.isReplied)

        second.attachments = [part("2", "costs.xlsx"), part("3", "logo.png", inline: true)]
        try await store.storeReaderContent([second], accountKey: accountKey)
        first.attachments = [part("2", "plan.pdf")]
        try await store.storeReaderContent([first], accountKey: accountKey)

        row = try #require(try self.row(in: container))
        #expect(row.attachmentNames == "plan.pdf\ncosts.xlsx")
    }

    // MARK: - Fixtures

    private func part(_ id: String, _ name: String, inline: Bool = false) -> BodyPart {
        var part = BodyPart()
        part.partID = id
        part.blobID = BlobID("b\(id)")
        part.name = name
        part.disposition = inline ? "inline" : "attachment"
        return part
    }

    private func seedMailboxes(_ store: SyncStore) async throws {
        var inbox = Mailbox(id: MailboxID("in"))
        inbox.name = "Inbox"
        inbox.role = .inbox
        var trash = Mailbox(id: MailboxID("bin"))
        trash.name = "Trash"
        trash.role = .trash
        _ = try await store.replaceMailboxes(
            [inbox, trash], accountKey: accountKey, state: StateToken(rawValue: "1"))
    }

    private func makeStore() -> (SyncStore, ModelContainer) {
        let container = MailStack.makeContainer(inMemory: true)
        return (SyncStore(modelContainer: container), container)
    }

    private func thread(_ ids: String...) -> MailThread {
        MailThread(id: ThreadID("t1"), emailIDs: ids.map { EmailID($0) })
    }

    private func email(
        _ id: String, at seconds: TimeInterval, subject: String, from name: String,
        isDraft: Bool = false
    ) -> Email {
        var email = Email(id: EmailID(id))
        email.threadID = ThreadID("t1")
        email.receivedAt = UTCDate(Date(timeIntervalSince1970: seconds))
        email.subject = subject
        email.preview = "\(id) says"
        email.keywords = KeywordSet(isDraft ? [.draft] : [])
        email.mailboxIDs = JMAPIDSet([MailboxID("in")])
        email.from = [EmailAddress(name: name, email: "\(name.lowercased())@example.com")]
        return email
    }

    private func row(in container: ModelContainer) throws -> StoredThread? {
        try ModelContext(container).fetch(FetchDescriptor<StoredThread>()).first
    }
}

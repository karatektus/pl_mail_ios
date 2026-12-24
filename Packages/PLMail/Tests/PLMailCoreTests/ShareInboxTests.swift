import Foundation
import Testing

@testable import PLMailCore

@Suite("What the share sheet hands over")
struct ShareInboxTests {
    private let root = FileManager.default.temporaryDirectory
        .appending(path: "shares-\(UUID().uuidString)", directoryHint: .isDirectory)

    private func file(_ text: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data(text.utf8).write(to: url)
        return url
    }

    @Test("a share is seen once it is complete, files and all")
    func roundTrip() throws {
        let inbox = ShareInbox(root: root)
        var draft = try inbox.begin()
        draft.message.subject = "Plan"
        try draft.add(copying: file("one"), name: "a.txt", type: "text/plain")
        try draft.add(Data("two".utf8), name: "b.txt", type: "text/plain")
        #expect(inbox.waiting().isEmpty, "Half a share must not open a composer.")

        try inbox.finish(draft)
        let message = try #require(inbox.waiting().first)

        #expect(message.subject == "Plan")
        #expect(message.files.map(\.name) == ["a.txt", "b.txt"])
        #expect(try Data(contentsOf: inbox.file(1, of: message)) == Data("two".utf8))

        inbox.remove(message.id)
        #expect(inbox.waiting().isEmpty)
    }

    @Test(
        "a name is only ever a name",
        arguments: [
            ("../../Library/x.plist", "x.plist"), ("/etc/passwd", "passwd"), ("/", "attachment"),
        ])
    func names(given: String, kept: String) throws {
        let inbox = ShareInbox(root: root)
        var draft = try inbox.begin()
        try draft.add(Data(), name: given, type: "text/plain")
        try inbox.finish(draft)

        #expect(inbox.waiting().first?.files.first?.name == kept)
    }

    // MARK: - Whose turn it is

    private func fill(_ subjects: [String]) throws -> ShareInbox {
        let inbox = ShareInbox(root: root)
        for (index, subject) in subjects.enumerated() {
            var draft = try inbox.begin()
            draft.message.subject = subject
            draft.message.sharedAt = Date(timeIntervalSince1970: Double(index))
            try inbox.finish(draft)
        }
        return inbox
    }

    @MainActor
    @Test("shares come one at a time, the oldest first, and stay until finished")
    func oneAtATime() throws {
        let intake = ShareIntake(inbox: try fill(["first", "second"]))
        let first = try #require(intake.next())

        #expect(first.subject == "first")
        #expect(intake.next() == nil, "A composer has the first one open.")
        #expect(ShareIntake(inbox: ShareInbox(root: root)).next()?.subject == "first")

        intake.finish(try #require(first.share?.id))
        #expect(intake.next()?.subject == "second")
    }

    @MainActor
    @Test("a declined share waits for the composer to close and is not lost")
    func postponed() throws {
        let intake = ShareIntake(inbox: try fill(["later"]))
        intake.postpone(try #require(intake.next()?.share?.id))

        #expect(intake.next() == nil)
        #expect(intake.isWaiting)

        intake.composerClosed()
        #expect(intake.next()?.subject == "later")
    }

    // MARK: - Subject and body

    private let page = URL(string: "https://plmail.example/a?b=1")

    @Test("a page's title becomes the subject and its address the body")
    func sharedPage() throws {
        var shared = SharedText(text: "plMail: mail at home")
        shared.links = [try #require(page)]

        #expect(shared.subject == "plMail: mail at home")
        #expect(shared.body == "https://plmail.example/a?b=1")
    }

    @Test("shared text is the body, once, though it arrives twice")
    func selection() {
        var shared = SharedText(text: "Two lines\nof it")
        shared.passages = ["Two lines\nof it"]

        #expect(shared.subject.isEmpty)
        #expect(shared.body == "Two lines\nof it")
    }

    @Test("text that holds its link already is not given it again")
    func linkInText() throws {
        var shared = SharedText(title: "Look", text: nil)
        shared.passages = ["See https://plmail.example/a?b=1 for more"]
        shared.links = [try #require(page)]

        #expect(shared.subject == "Look")
        #expect(shared.body == "See https://plmail.example/a?b=1 for more")
    }

    // MARK: - The link

    @Test("text travels in the link where there is no app group")
    func link() throws {
        let message = SharedMessage(subject: "50 % & more", text: "a+b\n\nü")
        let url = try #require(ShareLink.carrying(message))
        let request = try #require(ShareLink.request(from: url))

        #expect(request.subject == "50 % & more")
        #expect(request.body == "a+b\n\nü")
    }

    /// Any page can open one of these.
    @Test("a link names no recipient and is no pairing code")
    func linkIsHarmless() throws {
        let url = try #require(URL(string: "plmail://share?to=x@evil.example&subject=Hi&cc=y@z.de"))

        #expect(ShareLink.request(from: url)?.to.isEmpty == true)
        #expect(ShareLink.request(from: url)?.cc.isEmpty == true)
        #expect(ShareLink.request(from: try #require(ShareLink.waiting)) == nil)
        #expect(ShareLink.matches(try #require(URL(string: "plmail://pair?code=1"))) == false)
    }
}

import Foundation
import JMAPKit
import Testing

@testable import PLMailCore

/// What a home-screen widget can be set to, and what a tap on it asks for (#29).
@Suite("Widget lists")
struct WidgetListsTests {
    private func account(_ key: String, _ name: String, isPersonal: Bool = true) -> AccountSnapshot
    {
        var account = AccountSnapshot(accountKey: key, accountID: AccountID(key), name: name)
        account.isPersonal = isPersonal
        return account
    }

    private func box(
        _ account: String, _ id: String, _ name: String, role: MailboxRole? = nil,
        label: String? = nil, parent: String? = nil, unread: Int = 0
    ) -> MailboxSnapshot {
        MailboxSnapshot(
            accountKey: account, mailboxID: MailboxID(id), labelID: label.map { LabelID($0) },
            name: name, role: role, parentID: parent.map { MailboxID($0) }, color: nil,
            unreadThreads: unread, totalThreads: unread)
    }

    @Test("one account with tabs: the tabs, the inbox, then folders and labels")
    func oneAccount() {
        let lists = WidgetListSource(
            accounts: [account("a", "Home")],
            mailboxes: [
                box("a", "1", "Inbox", role: .inbox, unread: 5),
                box("a", "2", "Drafts", role: .drafts, unread: 3),
                box("a", "3", "Work", label: "7", unread: 1),
                box("a", "4", "Bills", label: "8", parent: "3", unread: 2),
            ],
            mainInboxAccountKeys: ["a"], tabs: [.primary, .social],
            unreadByTab: [.primary: ["a": 4]]
        ).lists()

        #expect(
            lists.map(\.id) == [
                "category:primary", "category:social", "unified:inbox", "unified:flagged",
                "unified:drafts", "label:8", "label:7",
            ])
        #expect(lists.map(\.unread) == [4, 0, 5, 0, 0, 2, 1])
        // Its parent tells a nested label from another of the same name.
        #expect(lists.first { $0.id == "label:8" }?.detail == "Work")
        #expect(lists[0].detail == nil)
    }

    @Test("several inboxes: each has its tabs, with only its own accounts' unread")
    func severalInboxes() {
        let lists = WidgetListSource(
            accounts: [account("a", "Home"), account("b", "Office")],
            mailboxes: [
                box("a", "1", "Inbox", role: .inbox, unread: 5),
                box("b", "2", "Inbox", role: .inbox, unread: 7),
            ],
            inboxes: [
                (UnifiedInbox(id: "1"), ["a"]), (UnifiedInbox(id: "2", name: "Work"), ["b"]),
            ],
            mainInboxAccountKeys: ["a"], tabs: [.primary],
            unreadByTab: [.primary: ["a": 1, "b": 6]]
        ).lists()

        let tabs = lists.filter { $0.group == .tabs }
        #expect(tabs.map(\.id) == ["uinboxcat:primary:1", "uinboxcat:primary:2"])
        #expect(tabs.map(\.unread) == [1, 6])
        #expect(tabs.last?.detail == "Work")
        #expect(
            lists.filter { $0.group == .inboxes }.map(\.id)
                == ["uinbox:1", "uinbox:2", "acct:a:mbox:1", "acct:b:mbox:2"])
    }

    @Test("a shared mailbox offers its inbox, and its folders stay out of the user's own")
    func sharedMailbox() {
        let lists = WidgetListSource(
            accounts: [account("a", "Home"), account("s", "Support", isPersonal: false)],
            mailboxes: [
                box("a", "1", "Inbox", role: .inbox), box("a", "2", "Sent", role: .sent),
                box("s", "3", "Inbox", role: .inbox, unread: 9),
                box("s", "4", "Sent", role: .sent, unread: 9),
                box("s", "5", "Tickets", label: "9"),
            ],
            mainInboxAccountKeys: ["a"]
        ).lists()

        #expect(
            lists.map(\.id) == [
                "unified:inbox", "acct:s:mbox:3", "unified:flagged", "unified:sent",
            ])
        #expect(lists.map(\.unread) == [0, 9, 0, 0])
    }

    @Test("a list that has gone leaves the inbox, not an empty widget")
    func aListThatHasGone() {
        let first = SharedMailList(
            feed: .unified(.inbox), group: .inboxes, name: "Inbox", symbolName: "tray")
        let tab = SharedMailList(
            feed: .category(.primary), group: .tabs, name: "Primary", symbolName: "person")
        let lists = SharedMailLists(lists: [tab, first])

        #expect(lists.list("label:12") == first)
        #expect(lists.list(nil) == first)
    }

    @Test(
        "every link comes back as it was sent",
        arguments: [
            WidgetLink.list(
                .mailbox(accountKey: "mail.example.org:8443/1", mailboxID: MailboxID("4"))),
            .list(.inboxCategory(inbox: "2", category: .social)),
            .thread(accountKey: "mail.example.org/1", threadID: "a&b=c"), .compose,
        ])
    func linksRoundTrip(link: WidgetLink) throws {
        let url = try #require(link.url)
        #expect(WidgetLink(url: url) == link)
    }

    @Test(
        "anything else under the scheme is left alone",
        arguments: [
            "plmail://pair?server=x&token=y", "plmail://list", "plmail://list?id=nonsense",
            "plmail://list?id=search:from:me", "https://list?id=unified:inbox",
        ])
    func otherLinks(text: String) throws {
        #expect(WidgetLink(url: try #require(URL(string: text))) == nil)
    }

    @Test("the first rows of a list, and nil for one the app has never loaded")
    func headOfAList() async throws {
        let store = SyncStore(modelContainer: MailStack.makeContainer(inMemory: true))
        let feed = FeedID.unified(.inbox).rawValue
        let mail = try [(1, "$seen"), (2, "$flagged")].map { number, keyword in
            try JSONDecoder().decode(
                Email.self,
                from: Data(
                    #"""
                    {"id":"e\#(number)","threadId":"t\#(number)","mailboxIds":{"in":true},
                     "subject":"Mail \#(number)","from":[{"name":"Ada","email":"ada@example.org"}],
                     "keywords":{"\#(keyword)":true},"receivedAt":"2026-12-0\#(number)T10:00:00Z"}
                    """#.utf8))
        }
        let threads = try [1, 2].map {
            try JSONDecoder().decode(
                MailThread.self, from: Data(#"{"id":"t\#($0)","emailIds":["e\#($0)"]}"#.utf8))
        }
        try await store.upsert(emails: mail, threads: threads, accountKey: "a", emailState: nil)
        #expect(try await store.isPaged(feedID: feed) == false)
        #expect(try await store.listHead(feedID: feed, limit: 5) == nil)

        try await store.appendFeedRows(
            [1, 2].map {
                FeedRow(
                    threadID: "t\($0)", emailID: "e\($0)",
                    sortDate: Date(timeIntervalSince1970: Double($0)))
            }, feedID: feed, accountKey: "a", cursor: FeedCursorSnapshot(isExhausted: true))

        let head = try #require(try await store.listHead(feedID: feed, limit: 5))
        #expect(head.map(\.subject) == ["Mail 2", "Mail 1"])
        #expect(head.map(\.isUnread) == [true, false])
        #expect(head.first?.sender == "Ada")
        #expect(try await store.listHead(feedID: feed, limit: 1)?.count == 1)
    }

    @Test("a tab counts the inbox's unread, not the bin's")
    func tabsCountTheInbox() async throws {
        let store = SyncStore(modelContainer: MailStack.makeContainer(inMemory: true))
        let boxes = [("in", MailboxRole.inbox), ("bin", .trash)].map { id, role in
            var box = Mailbox(id: MailboxID(id))
            box.name = id
            box.role = role
            return box
        }
        _ = try await store.replaceMailboxes(
            boxes, accountKey: "a", state: StateToken(rawValue: "1"))
        let mail = try [(1, "in"), (2, "bin")].map { number, box in
            try JSONDecoder().decode(
                Email.self,
                from: Data(
                    #"""
                    {"id":"e\#(number)","threadId":"t\#(number)","mailboxIds":{"\#(box)":true},
                     "keywords":{},"receivedAt":"2026-12-0\#(number)T10:00:00Z"}
                    """#.utf8))
        }
        let threads = try [1, 2].map {
            try JSONDecoder().decode(
                MailThread.self,
                from: Data(
                    #"{"id":"t\#($0)","emailIds":["e\#($0)"],"category":"primary"}"#
                        .utf8))
        }
        try await store.upsert(emails: mail, threads: threads, accountKey: "a", emailState: nil)

        #expect(try await store.unreadByTab([.primary], accountKeys: ["a"]) == [.primary: ["a": 1]])
        #expect(try await store.unreadByTab([.primary], accountKeys: ["b"]).isEmpty)
    }
}

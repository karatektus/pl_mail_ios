import Foundation
import JMAPKit
import Testing

@testable import PLMailCore

@Suite("The server's notification switches")
struct ServerNotificationScopeTests {
    private let mailboxes = [
        MailboxSnapshot(
            accountKey: "a", mailboxID: MailboxID("in"), labelID: LabelID("1"), name: "Inbox",
            role: .inbox,
            parentID: nil, color: nil, unreadThreads: 0, totalThreads: 0),
        MailboxSnapshot(
            accountKey: "a", mailboxID: MailboxID("w"), labelID: LabelID("7"), name: "Work",
            role: nil,
            parentID: nil, color: nil, unreadThreads: 0, totalThreads: 0),
        MailboxSnapshot(
            accountKey: "a", mailboxID: MailboxID("s"), labelID: LabelID("2"), name: "Sent",
            role: .sent,
            parentID: nil, color: nil, unreadThreads: 0, totalThreads: 0),
    ]

    @Test("a message's keys: its Inbox tab and its labels by id")
    func keys() {
        #expect(
            NotifyScopes.serverKeys(forMailboxIDs: ["in", "w"], category: "social", in: mailboxes)
                .sorted() == ["category:social", "label:7"])
        #expect(
            NotifyScopes.serverKeys(forMailboxIDs: ["in"], category: nil, in: mailboxes) == [
                "category:primary"
            ])
        #expect(NotifyScopes.serverKeys(forMailboxIDs: ["s"], category: nil, in: mailboxes).isEmpty)
    }

    private func message(_ boxes: Set<String>, category: String?) -> NewMailMessage {
        NewMailMessage(
            accountKey: "a", accountName: "A", threadID: "t", emailID: UUID().uuidString,
            receivedAt: .now,
            mailboxIDs: boxes, category: category)
    }

    @Test("the server's switches decide, and a muted account stays quiet")
    func permitted() {
        var policy = NotificationPolicy(serverScopes: ["category:primary", "label:7"])
        let primary = message(["in"], category: "primary")
        let social = message(["in"], category: "social")
        let work = message(["w"], category: nil)

        #expect(
            NewMailAnnouncement.permitted(
                [primary, social, work], mailboxes: mailboxes, policy: policy
            ).map(\.emailID)
                == [primary.emailID, work.emailID])

        policy.mutedAccounts = ["a"]
        #expect(
            NewMailAnnouncement.permitted([primary], mailboxes: mailboxes, policy: policy).isEmpty)
    }
}

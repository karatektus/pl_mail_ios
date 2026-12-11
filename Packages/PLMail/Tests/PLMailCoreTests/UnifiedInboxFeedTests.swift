import Foundation
import JMAPKit
import Testing

@testable import PLMailCore

@Suite("Unified inbox feeds")
struct UnifiedInboxFeedTests {
    @Test("an inbox and its tab survive the raw value")
    func roundTrip() {
        for feed in [FeedID.unifiedInbox("3"), .inboxCategory(inbox: "3", category: .social)] {
            #expect(FeedID(rawValue: feed.rawValue) == feed)
        }
    }

    @Test("an inbox carries tabs and narrows to its own tab")
    func narrowing() {
        #expect(FeedID.unifiedInbox("3").isUnifiedInbox)
        #expect(
            FeedID.unifiedInbox("3").narrowed(to: .updates)
                == .inboxCategory(inbox: "3", category: .updates))
        #expect(FeedID.unified(.inbox).narrowed(to: .updates) == .category(.updates))
        #expect(FeedID.inboxCategory(inbox: "3", category: .forums).category == .forums)
    }

    @Test("UnifiedInbox decodes the server's shape")
    func decodes() throws {
        let json =
            #"{"id":"2","name":null,"icon":"boxes-stacked","sortOrder":1,"isOther":true,"accountIds":[]}"#
        let inbox = try JSONDecoder().decode(UnifiedInbox.self, from: Data(json.utf8))
        #expect(inbox.isOther && inbox.name == nil && inbox.sortOrder == 1)
    }
}

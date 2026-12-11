import Foundation
import Testing

@testable import PLMailCore

@Suite("Trusted image senders")
struct TrustedSenderMatchingTests {
    @Test(
        "entries match as the server's do",
        arguments: [
            ("news@shop.test", "news@shop.test", true),
            ("news@shop.test", "other@shop.test", false),
            ("*@shop.test", "anyone@shop.test", true),
            ("*@shop.test", "anyone@sub.shop.test", false),
            ("news-*@shop.test", "news-weekly@shop.test", true),
            ("news-*@shop.test", "weekly@shop.test", false),
            ("*-noreply@shop.test", "orders-noreply@shop.test", true),
            ("a*b@x.test", "ab@x.test", true),
            ("a*b@x.test", "axxb@x.test", true),
            ("a*b@x.test", "axxc@x.test", false),
        ])
    func matching(entry: String, sender: String, expected: Bool) {
        #expect(RemoteContentPolicy.entry(entry, matches: sender) == expected)
    }

    @Test("the server's list replaces the device's, and always-show wins")
    func replaceAndAlways() throws {
        let defaults = try #require(UserDefaults(suiteName: "trusted-\(UUID().uuidString)"))
        let policy = RemoteContentPolicy(defaults: defaults)
        policy.allow(sender: "old@x.test")
        policy.replace(with: ["*@Shop.test"])

        #expect(policy.isAllowed(sender: "old@x.test") == false)
        #expect(policy.isAllowed(sender: "Deals@shop.test"))

        policy.setAlwaysShowImages(true)
        #expect(policy.isAllowed(sender: "anyone@else.test"))
    }
}

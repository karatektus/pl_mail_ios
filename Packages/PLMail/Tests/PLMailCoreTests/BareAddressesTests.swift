import Foundation
import JavaScriptCore
import Testing

@testable import PLMailCore

/// The web's own cases (`TextLinkifierTest`), put to both halves: the native
/// one for plain text and the script for HTML.
@Suite("Bare addresses")
struct BareAddressesTests {
    /// Text, then the pairs of address and target it holds.
    private static let cases: [(String, [[String]])] = [
        ("javascript:alert(1)", []),
        (#"https://example.org/"onmouseover="x"#, [["https://example.org/"]]),
        ("see www.example.org now", [["www.example.org", "https://www.example.org"]]),
        ("https://example.org.", [["https://example.org"]]),
        ("(https://example.org)", [["https://example.org"]]),
        ("https://example.org/Foo_(bar)", [["https://example.org/Foo_(bar)"]]),
        ("https://example.org/?a=1&b=2", [["https://example.org/?a=1&b=2"]]),
        ("https://example.org/a。次の文", [["https://example.org/a"]]),
        ("https://example.org/a…", [["https://example.org/a"]]),
        ("https://example.org/a’", [["https://example.org/a"]]),
        ("https://example.org/a*", [["https://example.org/a"]]),
        ("https://example.org/a\u{202E}gpj.exe", [["https://example.org/a"]]),
        ("https:// and www.", []),
        ("me@www.example.org", []),
        ("example.org, report.md", []),
        (
            "Café 🎉: https://example.org/a, HTTP://example.org/b.",
            [["https://example.org/a"], ["HTTP://example.org/b"]]
        ),
    ]

    @Test("Finds what the web finds, in plain text")
    func native() {
        for (text, expected) in Self.cases {
            let found = BareAddresses.find(in: text)
            #expect(
                found.map { (text as NSString).substring(with: $0.range) }
                    == expected.map(\.[0]), "\(text)")
            #expect(found.map(\.url.absoluteString) == expected.map { $0.last ?? "" }, "\(text)")
        }
    }

    private func script(_ text: String) throws -> [[String: Any]] {
        let context = try #require(JSContext())
        let addresses = try #require(context.evaluateScript(BareAddresses.script))
        let found = try #require(addresses.call(withArguments: [text]))
        #expect(context.exception == nil)

        return found.toArray() as? [[String: Any]] ?? []
    }

    @Test("And the same in HTML")
    func inTheWebView() throws {
        for (text, expected) in Self.cases {
            let found = try script(text)
            #expect(found.map { $0["text"] as? String } == expected.map(\.[0]), "\(text)")
            #expect(found.map { $0["href"] as? String } == expected.map(\.last), "\(text)")
            #expect(
                found.map { $0["offset"] as? Int }
                    == BareAddresses.find(in: text).map(\.range.location), "\(text)")
        }
    }

    /// A stranger writes the mail this reads. Recounting the brackets for each
    /// one taken off made this very text half a minute of work on the web.
    @Test("An address ending in very many brackets is quick", .timeLimit(.minutes(1)))
    func hostile() throws {
        let text = "https://example.org" + String(repeating: ")", count: 100_000)
        let clock = ContinuousClock()
        let time = try clock.measure {
            #expect(BareAddresses.find(in: text).first?.url.absoluteString == "https://example.org")
            let found = try script(text)
            #expect(found.first?["text"] as? String == "https://example.org")
        }

        #expect(time < .seconds(5))
    }
}

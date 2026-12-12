import Foundation
import JMAPKit
import Testing

@testable import PLMailCore

@Suite("Server preferences")
struct ServerPreferencesTests {
    @Test("the server's object decodes; a missing property is the web's default")
    func decodes() throws {
        let json = """
            {"id":"singleton","firstName":"E2E","lastName":"Tester","jobTitle":null,"markReadAfter":null,
             "swipeLeft":"trash","pinDurationDays":7,"signPlainMail":true}
            """
        let preferences = try JSONDecoder().decode(Preferences.self, from: Data(json.utf8))
        #expect(preferences.firstName == "E2E")
        #expect(preferences.markReadAfter == nil, "never")
        #expect(preferences.swipeLeft == "trash")
        #expect(preferences.pinDurationDays == 7)
        #expect(preferences.signPlainMail)
        #expect(preferences.conversationView, "absent: the default")

        let absent = try JSONDecoder().decode(Preferences.self, from: Data("{}".utf8))
        #expect(absent.markReadAfter == 0, "absent is at once, not never")
    }

    @Test("a patch names only what changed, in the server's spelling, nulls included")
    func patch() {
        var before = Preferences()
        before.jobTitle = "Engineer"
        var after = before
        after.jobTitle = nil
        after.markReadAfter = nil
        after.newestFirst = true
        after.swipeRight = "pin"

        let patch = ServerPreferences.patch(from: before, to: after)
        #expect(
            patch == [
                "jobTitle": .null, "markReadAfter": .null, "newestFirst": .bool(true),
                "swipeRight": .string("pin"),
            ])
        #expect(ServerPreferences.patch(from: before, to: before).isEmpty)
    }
}

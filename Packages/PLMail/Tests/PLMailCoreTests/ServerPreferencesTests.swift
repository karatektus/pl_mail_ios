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

    @Test("the sorting card's choices decode and patch under their own names")
    func sorting() throws {
        let json =
            #"{"inboxTabs":false,"tabSorting":"assistant","tabSortingOverridesProvider":true}"#
        let preferences = try JSONDecoder().decode(Preferences.self, from: Data(json.utf8))
        #expect(preferences.inboxTabs == false)
        #expect(preferences.tabSorting == "assistant")
        #expect(preferences.tabSortingOverridesProvider)

        var after = Preferences()
        after.tabSorting = "assistant"
        after.inboxTabs = false
        #expect(
            ServerPreferences.patch(from: Preferences(), to: after)
                == ["tabSorting": .string("assistant"), "inboxTabs": .bool(false)])

        let capability = try JSONDecoder().decode(
            PreferencesCapability.self, from: Data(#"{"tabSortingAssistant":true}"#.utf8))
        #expect(capability.tabSortingAssistant)
        #expect(capability.tabSortings == ["rules", "assistant"], "absent: both")
    }

    @Test("a move sends every item's new place in one update")
    func positions() {
        #expect(
            InboxSettings.positions(["primary", "c4", "social"]) == [
                "primary": ["sortOrder": .int(0)], "c4": ["sortOrder": .int(1)],
                "social": ["sortOrder": .int(2)],
            ])
    }

    @Test("only the assistant switches that moved are sent")
    func assistantFeatures() {
        var before = Preferences()
        before.assistantFeatures = ["search": true, "summary": true]
        var after = before
        after.assistantFeatures["summary"] = false
        after.assistantTranslateInto = "de"
        #expect(
            ServerPreferences.patch(from: before, to: after) == [
                "assistantFeatures": .object(["summary": .bool(false)]),
                "assistantTranslateInto": .string("de"),
            ])
    }

    @Test("a changed list key, the forward fold and the send wait patch under their names")
    func listLook() {
        var before = Preferences()
        before.messageList = ["preview": .string("one"), "avatars": .bool(true)]
        var after = before
        after.messageList["avatars"] = .bool(false)
        after.forwardQuoteFolded = false
        after.sendFeedback = "hold"
        #expect(
            ServerPreferences.patch(from: before, to: after) == [
                "messageList": .object(["avatars": .bool(false)]),
                "forwardQuoteFolded": .bool(false), "sendFeedback": .string("hold"),
            ])
    }
}

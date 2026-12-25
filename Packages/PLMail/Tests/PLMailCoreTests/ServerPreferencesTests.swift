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

    @MainActor
    @Test("the described settings are followed, and still hold at the next launch")
    func described() throws {
        let name = "described-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let client = JMAPClient(
            discoveryURL: try #require(URL(string: "https://mail.example/.well-known/jmap")),
            credential: .appPassword("plmail_test"),
            transport: URLSessionTransport(host: "mail.example"))

        let preferences = ServerPreferences(client: client, defaults: defaults)
        #expect(preferences.autoAdvance == .list)
        #expect(preferences.foldersBehindMore.isEmpty)

        preferences.adopt(described: [
            "autoAdvance": .string("previous"), "clock": .null,
            "sidebarMore.spam": .bool(true), "sidebarMore.starred": .bool(true),
            "sidebarMore.sent": .bool(false), "sidebarMore.unread": .bool(true),
        ])
        #expect(preferences.autoAdvance == .previous)
        #expect(preferences.foldersBehindMore == [.junk, .flagged])

        let relaunched = ServerPreferences(client: client, defaults: defaults)
        #expect(relaunched.autoAdvance == .previous)
        #expect(relaunched.foldersBehindMore == [.junk, .flagged])

        // An older server describes nothing.
        relaunched.adopt(described: [:])
        #expect(relaunched.autoAdvance == .list)
        #expect(relaunched.foldersBehindMore.isEmpty)
    }

    @Test("the clock changes the hours and leaves the rest to the language")
    func clock() {
        let date = Date(timeIntervalSince1970: 1_766_588_700)
        func text(_ language: String, _ choice: String?) -> String {
            var style = Date.FormatStyle(date: .omitted, time: .shortened)
            style.timeZone = .gmt
            return date.formatted(
                style.locale(AppClock.locale(Locale(identifier: language), choice: choice)))
        }
        #expect(text("en_US", "24") == "15:05")
        #expect(text("de_DE", nil) == "15:05")
        #expect(text("de_DE", "24") == "15:05")
        #expect(text("de_DE", "12").hasPrefix("3:05"))
        #expect(text("en_US", "sundial") == text("en_US", nil), "unknown follows the language")
    }

    @Test("the row above, the row below, or the list where there is none")
    func neighbours() {
        #expect(AutoAdvance.next.index(from: 0, count: 3) == 1)
        #expect(AutoAdvance.next.index(from: 2, count: 3) == nil)
        #expect(AutoAdvance.previous.index(from: 2, count: 3) == 1)
        #expect(AutoAdvance.previous.index(from: 0, count: 3) == nil)
        #expect(AutoAdvance.list.index(from: 1, count: 3) == nil)
        #expect(AutoAdvance(wire: "sideways") == .list)
    }
}

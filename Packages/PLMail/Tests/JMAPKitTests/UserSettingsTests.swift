import Foundation
import Testing

@testable import JMAPKit

@Suite("UserSettings")
struct UserSettingsTests {
    private func decode(_ json: String) throws -> CatalogueSetting {
        try JSONDecoder().decode(CatalogueSetting.self, from: Data(json.utf8))
    }

    @Test("a value sent as null is a value, not a missing one")
    func nullIsAValue() throws {
        let never = try decode(
            #"{"id":"a","area":"x","page":"p","card":"c","type":"number","label":"L","value":null,"nullable":true}"#
        )
        #expect(never.value == .null)
        let absent = try decode(
            #"{"id":"a","area":"x","page":"p","card":"c","type":"link","label":"L"}"#)
        #expect(absent.value == nil)
        #expect(absent.visible)
        #expect(absent.enabled)
    }

    @Test("options, limits and the web address come through")
    func fields() throws {
        let setting = try decode(
            #"{"id":"t","area":"x","page":"p","card":"c","type":"choice","label":"Zone","value":"UTC","options":[{"value":"UTC","label":"UTC"},{"value":"Europe/Berlin","label":"Berlin"}],"url":"https://mail.test/settings/x","min":0,"max":300}"#
        )
        #expect(setting.options.map(\.label) == ["UTC", "Berlin"])
        #expect(setting.url?.host == "mail.test")
        #expect(setting.max == 300)
    }

    @Test("search needs every word, in any case and with or without accents")
    func search() throws {
        let setting = try decode(
            #"{"id":"d","area":"x","page":"p","card":"c","type":"boolean","label":"Delete-now buttons","hint":"Removes mail for good","keywords":"löschen"}"#
        )
        #expect(setting.matches("delete NOW"))
        #expect(setting.matches("loschen"))
        #expect(setting.matches("good delete"))
        #expect(setting.matches("delete archive") == false)
        #expect(setting.matches("  ") == false)
    }
}

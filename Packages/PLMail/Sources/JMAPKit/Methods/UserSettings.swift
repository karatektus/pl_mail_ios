import Foundation

/// One setting of the web's settings tree, as the server describes it
/// (pl_mail#1030): an app draws it from this rather than from a copy of the
/// web's card, so a setting the web gains reaches the phone without a release.
public struct CatalogueSetting: Hashable, Sendable, Decodable, Identifiable {
    public var id: String
    public var area: String
    public var page: String
    public var card: String
    /// `boolean`, `choice`, `number`, `text` or `link`; anything else is drawn
    /// as a link.
    public var type: String
    public var label: String
    public var hint: String?
    public var keywords: String = ""
    public var visible = true
    /// The card on the web.
    public var url: URL?
    /// For a link: the editor an app may have for it.
    public var screen: String?
    public var value: JSONValue?
    public var `default`: JSONValue?
    public var enabled = true
    public var disabledReason: String?
    public var nullable = false
    public var nullLabel: String?
    public var options: [Option] = []
    public var min: Double?
    public var max: Double?
    public var step: Double?
    public var unit: String?
    public var maxLength: Int?
    public var multiline = false

    public struct Option: Hashable, Sendable, Decodable {
        public var value: JSONValue
        public var label: String
        public var hint: String?
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        area = try c.decode(String.self, forKey: .area)
        page = try c.decode(String.self, forKey: .page)
        card = try c.decode(String.self, forKey: .card)
        type = try c.decode(String.self, forKey: .type)
        label = try c.decode(String.self, forKey: .label)
        hint = try c.decodeIfPresent(String.self, forKey: .hint)
        keywords = try c.decodeIfPresent(String.self, forKey: .keywords) ?? ""
        visible = try c.decodeIfPresent(Bool.self, forKey: .visible) ?? true
        url = try c.decodeIfPresent(String.self, forKey: .url).flatMap(URL.init(string:))
        screen = try c.decodeIfPresent(String.self, forKey: .screen)
        // Present but null is a value of its own ("Never"), so not
        // decodeIfPresent's nil-for-null.
        value = c.contains(.value) ? try c.decode(JSONValue.self, forKey: .value) : nil
        `default` = c.contains(.default) ? try c.decode(JSONValue.self, forKey: .default) : nil
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        disabledReason = try c.decodeIfPresent(String.self, forKey: .disabledReason)
        nullable = try c.decodeIfPresent(Bool.self, forKey: .nullable) ?? false
        nullLabel = try c.decodeIfPresent(String.self, forKey: .nullLabel)
        options = try c.decodeIfPresent([Option].self, forKey: .options) ?? []
        min = try c.decodeIfPresent(Double.self, forKey: .min)
        max = try c.decodeIfPresent(Double.self, forKey: .max)
        step = try c.decodeIfPresent(Double.self, forKey: .step)
        unit = try c.decodeIfPresent(String.self, forKey: .unit)
        maxLength = try c.decodeIfPresent(Int.self, forKey: .maxLength)
        multiline = try c.decodeIfPresent(Bool.self, forKey: .multiline) ?? false
    }

    /// Whether every word of a search is in the label, hint or keywords, as
    /// the web's settings search matches: case and accents ignored. An empty
    /// search matches nothing.
    public func matches(_ query: String) -> Bool {
        let words = query.split(whereSeparator: \.isWhitespace)
        guard words.isEmpty == false else { return false }
        let text = [label, hint ?? "", keywords].joined(separator: " ")
        return words.allSatisfy {
            text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id, area, page, card, type, label, hint, keywords, visible, url, screen, value
        case `default`, enabled, disabledReason, nullable, nullLabel, options, min, max, step
        case unit, maxLength, multiline
    }
}

/// The areas, pages and cards the settings sit in, in the web's order.
public struct CatalogueArea: Hashable, Sendable, Decodable, Identifiable {
    public var id: String
    public var label: String
    public var pages: [Page]

    public struct Page: Hashable, Sendable, Decodable, Identifiable {
        public var id: String
        public var label: String
        public var visible: Bool
        public var cards: [Card]
    }

    public struct Card: Hashable, Sendable, Decodable, Identifiable {
        public var id: String
        public var label: String
    }
}

public struct UserSettingsGet: JMAPMethod {
    public static let name = "UserSettings/get"
    public static let capability = Capability.userSettings

    public struct Arguments: Encodable, Sendable {
        public var ids: [String]?
    }

    public struct Result: Decodable, Sendable {
        public var state: String
        public var list: [CatalogueSetting]
        public var tree: [CatalogueArea]
    }

    public var arguments = Arguments()

    /// - Parameter ids: The settings to read; nil for all of them.
    public init(ids: [String]? = nil) { arguments.ids = ids }
}

public struct UserSettingsSet: JMAPMethod {
    public static let name = "UserSettings/set"
    public static let capability = Capability.userSettings

    public struct Arguments: Encodable, Sendable {
        public var update: [String: [String: JSONValue]]
    }

    public struct Refusal: Decodable, Sendable {
        public var type: String
        public var description: String?
    }

    public struct Stored: Decodable, Sendable {
        public var value: JSONValue?
    }

    public struct Result: Decodable, Sendable {
        public var newState: String?
        /// Each id with null, or with what the server stored instead.
        public var updated: [String: Stored?]?
        public var notUpdated: [String: Refusal]?
    }

    public var arguments: Arguments

    /// One setting at a time, as each row saves on its own.
    public init(id: String, value: JSONValue) {
        arguments = Arguments(update: [id: ["value": value]])
    }
}

/// `urn:ietf:params:jmap:usersettings`, at the top of the Session.
public struct UserSettingsCapability: Hashable, Sendable, Decodable {
    public var types: [String] = []
    public var serverVersion: String?
}

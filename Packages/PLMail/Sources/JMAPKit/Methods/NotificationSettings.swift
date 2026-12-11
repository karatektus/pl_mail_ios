import Foundation

/// Which mail is worth a notification, per user (urn:plmail:params:jmap:notifications):
/// the switches that are on, as `category:<built-in>`, `tab:c<id>` or
/// `label:<labelId>`.
public struct NotificationSettings: Hashable, Sendable, Decodable {
    public var scopes: [String]
    public var skipRead: Bool

    private enum CodingKeys: String, CodingKey { case scopes, skipRead }

    public init(scopes: [String], skipRead: Bool = false) {
        self.scopes = scopes
        self.skipRead = skipRead
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        scopes = try c.decodeIfPresent([String].self, forKey: .scopes) ?? ["category:primary"]
        skipRead = try c.decodeIfPresent(Bool.self, forKey: .skipRead) ?? false
    }
}

/// `urn:plmail:params:jmap:notifications` in the Session.
public struct NotificationsCapability: Hashable, Sendable, Decodable {
    public var defaultScopes: [String]

    private enum CodingKeys: String, CodingKey { case defaultScopes }

    public init(defaultScopes: [String] = ["category:primary"]) {
        self.defaultScopes = defaultScopes
    }

    public init(from decoder: any Decoder) throws {
        let c = try? decoder.container(keyedBy: CodingKeys.self)
        defaultScopes =
            (try? c?.decodeIfPresent([String].self, forKey: .defaultScopes)) ?? ["category:primary"]
    }
}

public struct NotificationSettingsGet: JMAPMethod {
    public static let name = "NotificationSettings/get"
    public static let capability = Capability.notifications

    public struct Result: Decodable, Sendable {
        public var list: [NotificationSettings]
    }

    public var arguments = TemplateGet.Arguments()

    public init() {}
}

public struct NotificationSettingsSet: JMAPMethod {
    public static let name = "NotificationSettings/set"
    public static let capability = Capability.notifications

    public struct Patch: Encodable, Sendable {
        public var scopes: [String]
    }

    public struct Arguments: Encodable, Sendable {
        public var update: [String: Patch]
    }

    public struct Refusal: Decodable, Sendable {
        public var type: String
        public var description: String?
    }

    public struct Result: Decodable, Sendable {
        public var notUpdated: [String: Refusal]?
    }

    public var arguments: Arguments

    /// Replaces the whole list of switches that are on.
    public init(scopes: [String]) {
        arguments = Arguments(update: ["singleton": Patch(scopes: scopes)])
    }
}

import Foundation

/// `urn:plmail:params:jmap:remoteimages` in the Session.
public struct RemoteImagesCapability: Hashable, Sendable, Decodable {
    /// The user loads every message's images without asking.
    public var alwaysShowImages: Bool

    private enum CodingKeys: String, CodingKey { case alwaysShowImages }

    public init(alwaysShowImages: Bool = false) { self.alwaysShowImages = alwaysShowImages }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        alwaysShowImages = (try? c.decodeIfPresent(Bool.self, forKey: .alwaysShowImages)) ?? false
    }
}

/// A sender whose remote images load: an address, a pattern (`*` in the
/// local part) or a domain (`*@domain`). Per user.
public struct TrustedImageSender: Hashable, Sendable, Decodable, Identifiable {
    public var id: String
    public var address: String
    public var kind: String

    public init(id: String, address: String, kind: String) {
        self.id = id
        self.address = address
        self.kind = kind
    }
}

public struct TrustedImageSenderGet: JMAPMethod {
    public static let name = "TrustedImageSender/get"
    public static let capability = Capability.remoteImages

    public struct Result: Decodable, Sendable {
        public var state: String?
        public var list: [TrustedImageSender]
    }

    public var arguments = TemplateGet.Arguments()

    public init() {}
}

public struct TrustedImageSenderSet: JMAPMethod {
    public static let name = "TrustedImageSender/set"
    public static let capability = Capability.remoteImages

    public struct New: Encodable, Sendable {
        public var address: String
    }

    public struct Arguments: Encodable, Sendable {
        public var create: [String: New]?
        public var destroy: [String]?
        /// The reader's "Stop showing": every entry trusting these goes.
        public var distrust: [String]?
    }

    public struct Result: Decodable, Sendable {
        public var created: [String: TrustedImageSender]?
        public var destroyed: [String]?
    }

    public var arguments: Arguments

    public init(trust: [String] = [], destroy: [String]? = nil, distrust: [String]? = nil) {
        var create: [String: New]?
        if trust.isEmpty == false {
            create = Dictionary(
                uniqueKeysWithValues: trust.enumerated().map {
                    ("t\($0.offset)", New(address: $0.element))
                })
        }
        arguments = Arguments(create: create, destroy: destroy, distrust: distrust)
    }
}

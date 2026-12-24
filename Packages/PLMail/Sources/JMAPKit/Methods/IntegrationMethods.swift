import Foundation

/// `urn:plmail:params:jmap:integrations`: the services a person connected to
/// plMail. The server holds their credentials and does every transfer.
public struct IntegrationsCapability: Hashable, Sendable, Decodable {
    /// A file's preview, with `{integrationId}` and `{fileId}`; absent on a
    /// server from before pl_mail#943.
    public var thumbnailURL: URLTemplate?

    private enum CodingKeys: String, CodingKey { case thumbnailURL = "thumbnailUrl" }

    public init(thumbnailURL: URLTemplate? = nil) {
        self.thumbnailURL = thumbnailURL
    }

    public init(from decoder: any Decoder) throws {
        // PHP writes an empty object as `[]`.
        let c = try? decoder.container(keyedBy: CodingKeys.self)
        thumbnailURL = (try? c?.decodeIfPresent(URLTemplate.self, forKey: .thumbnailURL)) ?? nil
    }
}

/// A connected service (`Integration/get`): Nextcloud, Paperless, a photo
/// library. Named by its id; no host or credential leaves the server.
public struct IntegrationInfo: Hashable, Sendable, Decodable, Identifiable {
    /// What a destination is on this service.
    public enum DestinationKind: String, Hashable, Sendable {
        /// A tree: a folder can hold folders.
        case folder
        /// A photo library's albums, a flat list.
        case album
        /// A document archive's tags, a flat list.
        case tag
    }

    public var id: String
    public var name: String
    public var providerName: String?
    public var destinationKind: DestinationKind
    /// Media-type patterns the service takes; nil takes anything.
    public var acceptedTypes: [String]?
    /// Where a save goes when nothing else is said; nil is the service's own
    /// top level.
    public var defaultDestination: String?
    /// Where the last chosen save went, in the app or on the web.
    public var lastDestination: String?
    public var canUpload: Bool
    /// Whether it can be browsed and files taken from it.
    public var canAttach: Bool
    public var canThumbnail: Bool
    /// A photo library, drawn as a grid of photos rather than a list of names.
    public var isMediaLibrary: Bool

    public init(
        id: String, name: String, providerName: String? = nil,
        destinationKind: DestinationKind = .folder, acceptedTypes: [String]? = nil,
        defaultDestination: String? = nil, lastDestination: String? = nil,
        canUpload: Bool = true, canAttach: Bool = true, canThumbnail: Bool = false,
        isMediaLibrary: Bool = false
    ) {
        self.id = id
        self.name = name
        self.providerName = providerName
        self.destinationKind = destinationKind
        self.acceptedTypes = acceptedTypes
        self.defaultDestination = defaultDestination
        self.lastDestination = lastDestination
        self.canUpload = canUpload
        self.canAttach = canAttach
        self.canThumbnail = canThumbnail
        self.isMediaLibrary = isMediaLibrary
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, providerName, destinationKind, acceptedTypes, defaultDestination
        case lastDestination, canUpload, canAttach, canThumbnail, isMediaLibrary
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        providerName = try c.decodeIfPresent(String.self, forKey: .providerName)
        destinationKind =
            DestinationKind(
                rawValue: try c.decodeIfPresent(String.self, forKey: .destinationKind) ?? "")
            ?? .folder
        acceptedTypes = try c.decodeIfPresent([String].self, forKey: .acceptedTypes)
        defaultDestination = try c.decodeIfPresent(String.self, forKey: .defaultDestination)
        lastDestination = try c.decodeIfPresent(String.self, forKey: .lastDestination)
        // A server from before it said so listed only what takes an upload.
        canUpload = try c.decodeIfPresent(Bool.self, forKey: .canUpload) ?? true
        canAttach = try c.decodeIfPresent(Bool.self, forKey: .canAttach) ?? false
        canThumbnail = try c.decodeIfPresent(Bool.self, forKey: .canThumbnail) ?? false
        isMediaLibrary = try c.decodeIfPresent(Bool.self, forKey: .isMediaLibrary) ?? false
    }

    /// Whether a file of a type could be saved here: a photo library refuses
    /// a PDF.
    public func accepts(type: String) -> Bool {
        guard let acceptedTypes else { return true }

        let mime =
            type.prefix { $0 != ";" }.trimmingCharacters(in: .whitespaces).lowercased()

        return acceptedTypes.contains { pattern in
            pattern.hasSuffix("/*")
                ? mime.hasPrefix(pattern.dropLast()) : mime == pattern.lowercased()
        }
    }
}

public struct IntegrationGet: JMAPMethod {
    public static let name = "Integration/get"
    public static let capability = Capability.integrations

    public struct Result: Decodable, Sendable {
        public var list: [IntegrationInfo]
    }

    public var arguments = TemplateGet.Arguments()

    public init() {}
}

/// Why one file did not make it, in the service's own words where it has any.
public struct IntegrationRefusal: Hashable, Sendable, Decodable {
    public var type: String
    public var description: String?
}

/// One thing in a connection's folder: a file, or a folder to open. A person
/// in a photo library is a folder with a portrait.
public struct IntegrationEntry: Hashable, Sendable, Decodable, Identifiable {
    public var id: String
    public var name: String
    public var kind: String
    public var isFolder: Bool
    public var size: Int?
    public var type: String?
    public var modifiedAt: Date?

    public var isPerson: Bool { kind == "person" }
    public var isVideo: Bool { type?.hasPrefix("video/") == true }

    public init(
        id: String, name: String, kind: String = "file", isFolder: Bool = false,
        size: Int? = nil, type: String? = nil, modifiedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.isFolder = isFolder
        self.size = size
        self.type = type
        self.modifiedAt = modifiedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, kind, isFolder, size, type, modifiedAt
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? "file"
        isFolder = try c.decodeIfPresent(Bool.self, forKey: .isFolder) ?? false
        size = try c.decodeIfPresent(Int.self, forKey: .size)
        type = try c.decodeIfPresent(String.self, forKey: .type)
        // A date it cannot read costs the photo its heading, not the listing.
        modifiedAt = try c.decodeIfPresent(String.self, forKey: .modifiedAt)
            .flatMap { try? Date($0, strategy: .iso8601) }
    }
}

/// One month of a photo library: browsing its timeline from ``cursor`` opens
/// the library there.
public struct IntegrationMonth: Hashable, Sendable, Decodable, Identifiable {
    public var cursor: String
    /// The year.
    public var label: String
    public var count: Int
    /// The month's English name, for a server that does not send ``month``.
    public var title: String
    /// `2026-07`.
    public var month: String?

    public var id: String { cursor }

    public init(
        cursor: String, label: String, count: Int, title: String = "", month: String? = nil
    ) {
        self.cursor = cursor
        self.label = label
        self.count = count
        self.title = title
        self.month = month
    }

    private enum CodingKeys: String, CodingKey { case cursor, label, count, title, month }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        cursor = try c.decode(String.self, forKey: .cursor)
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        count = try c.decodeIfPresent(Int.self, forKey: .count) ?? 0
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        month = try c.decodeIfPresent(String.self, forKey: .month)
    }
}

/// `Integration/browse`: one page of one folder, the root without an id.
public struct IntegrationBrowse: JMAPMethod {
    public static let name = "Integration/browse"
    public static let capability = Capability.integrations

    public struct Arguments: Encodable, Sendable {
        public var integrationId: String
        public var folderId: String?
        public var cursor: String?
        public var query: String?
    }

    public struct Result: Decodable, Sendable {
        public var entries: [IntegrationEntry]
        /// The root first, this folder last.
        public var breadcrumb: [IntegrationEntry]
        /// Sideways jumps, such as a photo library's albums and people.
        public var shortcuts: [IntegrationEntry]
        public var nextCursor: String?
        public var canSearch: Bool
        /// A photo library's months, newest first; empty anywhere else.
        public var buckets: [IntegrationMonth]

        private enum CodingKeys: String, CodingKey {
            case entries, breadcrumb, shortcuts, nextCursor, canSearch, buckets
        }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            entries = try c.decodeIfPresent([IntegrationEntry].self, forKey: .entries) ?? []
            breadcrumb =
                try c.decodeIfPresent([IntegrationEntry].self, forKey: .breadcrumb) ?? []
            shortcuts = try c.decodeIfPresent([IntegrationEntry].self, forKey: .shortcuts) ?? []
            nextCursor = try c.decodeIfPresent(String.self, forKey: .nextCursor)
            canSearch = try c.decodeIfPresent(Bool.self, forKey: .canSearch) ?? false
            buckets = try c.decodeIfPresent([IntegrationMonth].self, forKey: .buckets) ?? []
        }
    }

    public var arguments: Arguments

    public init(
        integrationID: String, folderID: String? = nil, cursor: String? = nil,
        query: String? = nil
    ) {
        arguments = Arguments(
            integrationId: integrationID, folderId: folderID, cursor: cursor, query: query)
    }
}

/// `Integration/fetch`: the server takes files from a connection and keeps
/// each as an upload of the account, to attach like any other.
public struct IntegrationFetch: JMAPMethod {
    public static let name = "Integration/fetch"
    public static let capability = Capability.integrations

    public struct Arguments: Encodable, Sendable {
        public var accountId: AccountID
        public var integrationId: String
        public var fileIds: [String]
    }

    public struct File: Hashable, Sendable, Decodable {
        public var blobId: BlobID
        public var type: String
        public var size: Int
        public var name: String

        public init(blobId: BlobID, type: String, size: Int, name: String) {
            self.blobId = blobId
            self.type = type
            self.size = size
            self.name = name
        }
    }

    public struct Result: Decodable, Sendable {
        public var created: [String: File]
        public var notCreated: [String: IntegrationRefusal]

        private enum CodingKeys: String, CodingKey { case created, notCreated }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            // PHP writes an empty map as `[]`.
            created = (try? c.decode([String: File].self, forKey: .created)) ?? [:]
            notCreated =
                (try? c.decode([String: IntegrationRefusal].self, forKey: .notCreated)) ?? [:]
        }
    }

    public var arguments: Arguments

    public init(accountID: AccountID, integrationID: String, fileIDs: [String]) {
        arguments = Arguments(
            accountId: accountID, integrationId: integrationID, fileIds: fileIDs)
    }
}

/// `Integration/upload`: the server saves attachments to a connection. The
/// file never passes through the phone.
public struct IntegrationUpload: JMAPMethod {
    public static let name = "Integration/upload"
    public static let capability = Capability.integrations

    public struct Arguments: Encodable, Sendable {
        public var accountId: AccountID
        public var integrationId: String
        public var blobIds: [BlobID]
        /// A folder, album or tag. Nil saves to the connection's default; an
        /// empty one is the service's top level, which is a choice.
        public var destination: String?
    }

    public struct Result: Decodable, Sendable {
        public var uploaded: [BlobID]
        public var notUploaded: [String: IntegrationRefusal]

        private enum CodingKeys: String, CodingKey { case uploaded, notUploaded }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            uploaded = try c.decodeIfPresent([BlobID].self, forKey: .uploaded) ?? []
            notUploaded =
                (try? c.decode([String: IntegrationRefusal].self, forKey: .notUploaded)) ?? [:]
        }
    }

    public var arguments: Arguments

    public init(
        accountID: AccountID, integrationID: String, blobIDs: [BlobID], destination: String?
    ) {
        arguments = Arguments(
            accountId: accountID, integrationId: integrationID, blobIds: blobIDs,
            destination: destination)
    }
}

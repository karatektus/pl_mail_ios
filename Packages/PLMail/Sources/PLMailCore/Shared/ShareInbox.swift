public import Foundation

/// One thing shared from another app, on its way into a composer (#41).
public struct SharedMessage: Codable, Hashable, Sendable, Identifiable {
    public struct File: Codable, Hashable, Sendable {
        public var name: String
        public var type: String

        public init(name: String, type: String) {
            self.name = name
            self.type = type
        }
    }

    public var id: UUID
    public var subject: String
    /// Plain text, always: another app's HTML stays out of the editor.
    public var text: String
    public var files: [File]
    /// Names of files the other app would not give up, for the composer to say.
    public var unreadable: [String] = []
    public var sharedAt: Date

    public init(
        id: UUID = UUID(), subject: String = "", text: String = "", files: [File] = [],
        sharedAt: Date = .now
    ) {
        self.id = id
        self.subject = subject
        self.text = text
        self.files = files
        self.sharedAt = sharedAt
    }
}

/// Where the share extension leaves what was shared, and the app finds it.
///
/// A folder in the app group and not a message between the two: the app may
/// not be running, may have no account yet, or may be ended while the composer
/// is open. Whatever is here is offered again until a composer is done with it.
public struct ShareInbox: Sendable {
    private let root: URL

    public init(root: URL) {
        self.root = root
    }

    /// Nil in a build without the app group, which a free Apple ID cannot sign.
    public static var appGroup: ShareInbox? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: SharedMailStore.suiteName)
            .map { ShareInbox(root: $0.appending(path: "Shares", directoryHint: .isDirectory)) }
    }

    /// A folder to collect one share's files in. The app does not see it until
    /// ``finish(_:)``, so it never opens a share that is still being copied.
    /// - Throws: Whatever kept the folder from being made.
    public func begin() throws -> Draft {
        let id = UUID()
        let folder = root.appending(path: ".\(id.uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return Draft(message: SharedMessage(id: id), folder: folder)
    }

    /// A share still being collected.
    public struct Draft: Sendable {
        public var message: SharedMessage
        fileprivate let folder: URL

        /// Takes a file in.
        ///
        /// - Parameters:
        ///   - source: Where it is now. Copied, not read: a video does not fit
        ///     into the memory an extension is given.
        ///   - name: What the attachment is called. Never used as a path.
        ///   - type: Its media type.
        /// - Throws: Whatever kept it from being copied.
        public mutating func add(copying source: URL, name: String, type: String) throws {
            try FileManager.default.copyItem(at: source, to: nextFile)
            message.files.append(.init(name: Self.clean(name), type: type))
        }

        /// The same for something that only exists in memory.
        ///
        /// - Parameters:
        ///   - data: The file's bytes.
        ///   - name: What the attachment is called.
        ///   - type: Its media type.
        /// - Throws: Whatever kept it from being written.
        public mutating func add(_ data: Data, name: String, type: String) throws {
            try data.write(to: nextFile)
            message.files.append(.init(name: Self.clean(name), type: type))
        }

        private var nextFile: URL { folder.appending(path: String(message.files.count)) }

        private static func clean(_ name: String) -> String {
            let last = name.split(separator: "/").last.map(String.init) ?? ""
            return last.isEmpty ? "attachment" : last
        }
    }

    /// Hands a share over to the app.
    /// - Parameter draft: What was collected.
    /// - Throws: Whatever kept it from being written.
    public func finish(_ draft: Draft) throws {
        try JSONEncoder().encode(draft.message).write(to: draft.folder.appending(path: Self.index))
        try FileManager.default.moveItem(at: draft.folder, to: folder(of: draft.message.id))
    }

    /// Drops a share that could not be collected, or was called off.
    public func abandon(_ draft: Draft) {
        try? FileManager.default.removeItem(at: draft.folder)
    }

    /// What is waiting, the oldest first.
    public func waiting() -> [SharedMessage] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path())) ?? []
        return names.filter { $0.hasPrefix(".") == false }
            .compactMap { name in
                let index = root.appending(path: name).appending(path: Self.index)
                guard let data = try? Data(contentsOf: index) else { return nil }
                return try? JSONDecoder().decode(SharedMessage.self, from: data)
            }
            .sorted { $0.sharedAt < $1.sharedAt }
    }

    /// Where one of a share's files is.
    /// - Parameters:
    ///   - position: Its place in ``SharedMessage/files``.
    ///   - message: The share it came with.
    /// - Returns: A file in the app group, there until ``remove(_:)``.
    public func file(_ position: Int, of message: SharedMessage) -> URL {
        folder(of: message.id).appending(path: String(position))
    }

    public func remove(_ id: SharedMessage.ID) {
        try? FileManager.default.removeItem(at: folder(of: id))
    }

    /// Everything, copies cut short among it: somebody else may sign in next.
    public func removeAll() {
        try? FileManager.default.removeItem(at: root)
    }

    private static let index = "share.json"

    private func folder(of id: SharedMessage.ID) -> URL {
        root.appending(path: id.uuidString, directoryHint: .isDirectory)
    }
}

/// What other apps put into a share, sorted into a subject and a body.
///
/// There is no field for either. A browser sends the page's title as the
/// item's text and its address as an attachment; a text selection arrives as
/// both; some apps set a title.
public struct SharedText: Sendable {
    public var title: String?
    public var text: String?
    public var passages: [String] = []
    public var links: [URL] = []

    public init(title: String? = nil, text: String? = nil) {
        self.title = title
        self.text = text
    }

    public var subject: String {
        if let title = Self.trimmed(title) { return Self.singleLine(title) }
        return captionsLink ? Self.singleLine(Self.trimmed(text) ?? "") : ""
    }

    public var body: String {
        var parts = passages.compactMap(Self.trimmed)
        if parts.isEmpty, captionsLink == false, let text = Self.trimmed(text) { parts = [text] }
        for link in links.map(\.absoluteString)
        where parts.contains(where: { $0.contains(link) }) == false {
            parts.append(link)
        }
        // A blank line between them: separate things, not one paragraph.
        return parts.joined(separator: "\n\n")
    }

    /// Whether the item's own text is a link's title and not something to send:
    /// one short line beside an address, and no other text.
    private var captionsLink: Bool {
        guard links.isEmpty == false, passages.compactMap(Self.trimmed).isEmpty,
            let text = Self.trimmed(text)
        else { return false }
        return text.count <= 200 && text.contains(where: \.isNewline) == false
            && links.contains { text.contains($0.absoluteString) } == false
    }

    private static func trimmed(_ text: String?) -> String? {
        let text = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? nil : text
    }

    private static func singleLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ")
    }
}

/// The link the extension opens the app with.
public enum ShareLink {
    /// "Look into the inbox."
    public static let waiting = URL(string: "plmail://share")

    /// Text alone, for a build without the app group.
    public static func carrying(_ message: SharedMessage) -> URL? {
        var components = URLComponents()
        components.scheme = "plmail"
        components.host = "share"
        components.queryItems = [
            URLQueryItem(name: "subject", value: message.subject),
            URLQueryItem(name: "body", value: message.text),
        ]
        return components.url
    }

    /// Whether `url` is one of these.
    public static func matches(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "plmail" && url.host()?.lowercased() == "share"
    }

    /// The message a link carries, or nil when it only points at the inbox.
    ///
    /// Read as a `mailto:` link, limits included: any page can open a
    /// `plmail:` address, so it may do no more here than it could there.
    public static func request(from url: URL) -> MailtoRequest? {
        guard matches(url),
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .percentEncodedQuery,
            let link = URL(string: "mailto:?\(query)"), var request = Mailto.parse(link)
        else { return nil }
        request.to = []
        request.cc = []
        request.bcc = []
        return request.isEmpty ? nil : request
    }
}

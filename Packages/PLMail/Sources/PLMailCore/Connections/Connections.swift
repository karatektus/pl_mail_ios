import Foundation
public import JMAPKit
import Observation

/// The services a person connected to plMail, for taking files from and saving
/// them to (#38).
///
/// The server does every transfer: a scan does not travel down to the phone
/// and back up over a metered link, and no credential of a connected service
/// is ever here.
@MainActor
@Observable
public final class Connections {
    /// How long to wait for a service that is moving a file.
    ///
    /// The server answers once the service has, and somebody's own server on a
    /// slow line says nothing for longer than the usual half minute.
    static let patience: TimeInterval = 115

    /// Every connection, as of the last ``refresh()``. Empty where the server
    /// has none, or none for this person.
    public private(set) var all: [IntegrationInfo] = []

    private let client: JMAPClient
    private var thumbnailURL: URLTemplate?
    private var readAt: Date?

    public init(client: JMAPClient) {
        self.client = client
    }

    /// Reads the list again. Asked for each time something is about to offer
    /// them: they change on the web.
    public func refresh() async {
        guard let session = try? await client.session() else { return }
        guard let capability = session.capabilities.integrations else {
            all = []
            return
        }
        thumbnailURL = capability.thumbnailURL

        var builder = RequestBuilder(session: session)
        let get = builder.add(IntegrationGet())
        // Out of reach is no news about them; what was known stays offered.
        if let list = try? await client.send(builder).result(of: get).list { all = list }
    }

    /// The same, unless it was asked a moment ago: every message with a file
    /// in it wants the list, and a conversation has many.
    public func refreshIfOld(now: Date = .now) async {
        if let readAt, now.timeIntervalSince(readAt) < 60 { return }
        readAt = now
        await refresh()
    }

    /// Where files can be attached from.
    public var sources: [IntegrationInfo] { all.filter(\.canAttach) }

    /// Where a file of a type can be saved.
    public func targets(forType type: String) -> [IntegrationInfo] {
        all.filter { $0.canUpload && $0.accepts(type: type) }
    }

    func browse(
        _ source: IntegrationInfo, folderID: String?, cursor: String?, query: String?
    ) async throws -> IntegrationBrowse.Result {
        var builder = RequestBuilder(session: try await client.session())
        let browse = builder.add(
            IntegrationBrowse(
                integrationID: source.id, folderID: folderID, cursor: cursor, query: query))
        return try await client.send(builder, patience: Self.patience).result(of: browse)
    }

    /// What a round of attaching came to.
    public struct Fetched: Sendable {
        public var files: [IntegrationFetch.File] = []
        /// What did not come and why, a sentence for each.
        public var failures: [String] = []
    }

    /// Has the server take files into an account, one after another.
    ///
    /// One call each: a single call for twenty videos says nothing until the
    /// last has arrived, which is longer than any request may take, and a file
    /// that fails would be told apart no better.
    ///
    /// - Parameters:
    ///   - entries: The files, from ``ConnectionBrowser/chosen``.
    ///   - source: The connection they are in.
    ///   - accountID: The account of the message they go into.
    ///   - progress: Told how many are done, after each.
    /// - Returns: What arrived, and what did not.
    public func fetch(
        _ entries: [IntegrationEntry], from source: IntegrationInfo, into accountID: AccountID,
        progress: (Int) -> Void = { _ in }
    ) async -> Fetched {
        var fetched = Fetched()

        for (index, entry) in entries.enumerated() {
            if Task.isCancelled { break }

            do {
                var builder = RequestBuilder(session: try await client.session())
                let fetch = builder.add(
                    IntegrationFetch(
                        accountID: accountID, integrationID: source.id, fileIDs: [entry.id]))
                let result = try await client.send(builder, patience: Self.patience)
                    .result(of: fetch)

                if var file = result.created[entry.id] {
                    if file.name.isEmpty { file.name = entry.name }
                    fetched.files.append(file)
                } else {
                    fetched.failures.append(
                        Self.sentence(about: entry.name, refusal: result.notCreated[entry.id]))
                }
            } catch {
                fetched.failures.append("\(entry.name): \(Self.reason(for: error))")
            }
            progress(index + 1)
        }

        return fetched
    }

    /// Saves an attachment to a connection.
    ///
    /// - Parameters:
    ///   - blobID: The attachment, in the account it is in.
    ///   - accountID: That account.
    ///   - target: Where to.
    ///   - destination: A folder, album or tag there; nil for the default.
    /// - Returns: Why it was not saved, or nil when it was.
    public func save(
        blobID: String, accountID: AccountID, to target: IntegrationInfo, destination: String?
    ) async -> String? {
        do {
            var builder = RequestBuilder(session: try await client.session())
            let upload = builder.add(
                IntegrationUpload(
                    accountID: accountID, integrationID: target.id, blobIDs: [BlobID(blobID)],
                    destination: destination))
            let result = try await client.send(builder, patience: Self.patience)
                .result(of: upload)

            guard result.uploaded.contains(BlobID(blobID)) else {
                return result.notUploaded[blobID]?.description
                    ?? String(localized: "The service did not take the file.", bundle: .module)
            }

            // The next save opens where this one went.
            if let destination, let index = all.firstIndex(where: { $0.id == target.id }) {
                all[index].lastDestination = destination
            }
            return nil
        } catch {
            return Self.reason(for: error)
        }
    }

    /// A file's preview, or nil where the service has none for it.
    public func thumbnail(of entry: IntegrationEntry, in source: IntegrationInfo) async -> Data? {
        guard
            source.canThumbnail,
            let url = thumbnailURL?.expanded([
                "integrationId": source.id, "fileId": entry.id,
            ])
        else { return nil }

        return try? await client.data(atPath: url.absoluteString)
    }

    // MARK: - Reasons

    private static func sentence(about name: String, refusal: IntegrationRefusal?) -> String {
        if refusal?.type == "tooLarge" {
            return String(localized: "\(name) is too large to attach.", bundle: .module)
        }
        guard let reason = refusal?.description else {
            return String(localized: "\(name) could not be fetched.", bundle: .module)
        }
        return "\(name): \(reason)"
    }

    /// The service's own reason where the server passed one on: it is the one
    /// that says what to do about it.
    static func reason(for error: any Error) -> String {
        if case .methodFailed(_, let description?, _) = error as? JMAPError { return description }
        return String(localized: "Couldn't reach the server.", bundle: .module)
    }
}

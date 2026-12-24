import Foundation
import JMAPKit
import PGPKit
import SMIMEKit
import os

/// Hands decrypted mail to the server, for accounts whose owner chose to keep
/// it there: search, filters and dates then work on it. The server has no keys,
/// so a device that does opens each message and uploads what was inside, as the
/// web does in an open browser. Nothing of it is kept here.
///
/// Runs after a sync, and quietly: what does not open is left for the person to
/// see when they open it.
@MainActor
public final class DecryptedMailKeeper {
    /// How many messages one round asks for, and how many rounds a run has:
    /// the next sync carries on where a hundred were not enough.
    private static let batch = 25
    private static let rounds = 4

    private let client: JMAPClient
    private let encryption: EncryptionService
    private var isRunning = false
    /// Messages the keys here do not open, which the server goes on naming:
    /// without this every sync would download them again. Forgotten when the
    /// keys change, since a new one may open them.
    private var unopenable: Set<BlobID> = []
    private var keysTried: [String] = []
    private let logger = Logger(subsystem: "de.plmail", category: "decrypted-mail")

    public init(client: JMAPClient, encryption: EncryptionService) {
        self.client = client
        self.encryption = encryption
    }

    /// Works through what is waiting, in every account that keeps its mail.
    /// - Returns: How many messages the server took.
    @discardableResult
    public func run() async -> Int {
        // Two syncs can end close together, and two runs would decrypt and
        // upload the same messages twice.
        guard isRunning == false else { return 0 }
        isRunning = true
        defer { isRunning = false }

        guard let session = try? await client.session(), let keys = session.capabilities.keys,
            keys.decryptedMailAllowed
        else { return 0 }
        let accounts = session.accounts
            .filter { $0.value.accountCapabilities.keys?.keepsDecryptedMail == true }
            .map(\.key).sorted { $0.rawValue < $1.rawValue }
        guard accounts.isEmpty == false else { return 0 }
        if encryption.state == .unknown { await encryption.refresh() }
        guard encryption.state == .unlocked else { return 0 }

        let fingerprints =
            encryption.addressKeys.map(\.fingerprint) + encryption.certificates.map(\.fingerprint)
            + encryption.mailboxKeys.map(\.fingerprint)
        if fingerprints != keysTried {
            unopenable = []
            keysTried = fingerprints
        }

        var kept = 0
        for account in accounts {
            // One account's refusal is that account's. The order never
            // changes, so ending the run on it would starve the ones after.
            do {
                kept += try await keep(account, in: session, upTo: keys.maxDecryptedMailSize)
            } catch {
                logger.error(
                    "Account \(account.rawValue, privacy: .public): \(error, privacy: .public)")
            }
        }
        return kept
    }

    private func keep(
        _ account: AccountID, in session: Session, upTo limit: Int?
    ) async throws -> Int {
        var tried: Set<EmailID> = []
        var kept = 0
        for _ in 0..<Self.rounds {
            try Task.checkCancellation()
            var asking = RequestBuilder(session: session)
            let call = asking.add(DecryptedMailPending(accountID: account, limit: Self.batch))
            let ids = try await client.send(asking).result(of: call).ids
                .filter { tried.insert($0).inserted }
            guard ids.isEmpty == false else { break }

            var uploads: [EmailID: BlobID] = [:]
            for (id, source) in try await sources(of: ids, account: account, session: session)
            where unopenable.contains(source) == false {
                uploads[id] = await handOver(source, account: account, upTo: limit)
            }
            // Asking again would name the same messages.
            guard uploads.isEmpty == false else { break }

            var storing = RequestBuilder(session: session)
            let store = storing.add(DecryptedMailStore(accountID: account, emails: uploads))
            kept += try await client.send(storing).result(of: store).stored.count
        }
        return kept
    }

    /// The messages as they arrived.
    private func sources(
        of ids: [EmailID], account: AccountID, session: Session
    ) async throws -> [(EmailID, BlobID)] {
        var builder = RequestBuilder(session: session)
        let call = builder.add(
            EmailGet(accountID: account, ids: .value(ids), properties: ["id", "blobId"]))
        return try await client.send(builder).result(of: call).list.compactMap { email in
            email.blobID.map { (email.id, $0) }
        }
    }

    /// One message, opened and uploaded; nil when it did not open or fit.
    private func handOver(
        _ source: BlobID, account: AccountID, upTo limit: Int?
    ) async -> BlobID? {
        do {
            let raw = try await client.download(
                blobID: source, accountID: account, type: "message/rfc822")
            let keys = encryption.decryptionKeys(for: account)
            let identities = encryption.certificates.map(\.identity)
            let inner = await Task.detached(priority: .utility) {
                try? EncryptedMail.inner(of: raw, keys: keys, identities: identities)
            }.value
            guard let inner, inner.isEmpty == false, inner.count <= limit ?? .max else {
                unopenable.insert(source)
                return nil
            }
            return try await client.upload(inner, type: "message/rfc822", accountID: account).blobID
        } catch {
            logger.info("Not handed over: \(error, privacy: .public)")
            return nil
        }
    }
}

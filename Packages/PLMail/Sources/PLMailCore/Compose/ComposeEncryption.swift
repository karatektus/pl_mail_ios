import Foundation
import JMAPKit

/// The lock in the composer (pl_mail#28) and the per-recipient rules behind
/// it (#7, pl_mail#703), decided exactly as the web decides.
public enum EncryptionMode: String, Sendable, Hashable {
    case auto, on, off
}

/// A recipient's stored rule: `always`, `never` or `auto`.
public enum RecipientEncryption: String, Sendable, Hashable, CaseIterable {
    case always, never, auto
}

/// What this message will be.
public struct EncryptionPlan: Sendable, Equatable {
    public enum Block: Sendable, Equatable {
        /// Switched on, and these recipients have no key.
        case missing([String])
        /// Some recipients have keys and these do not, and a recipient's rule
        /// says their mail must never go unencrypted.
        case partial([String])
    }

    public var encrypt = false
    public var blocked: Block?
    /// Recipients without a key when the others have one: the message goes
    /// plain, and the composer says why.
    public var partial: [String] = []

    /// Decides from the lock, the addresses and what is known of them.
    public static func decide(
        mode: EncryptionMode, emails: [String], infos known: [String: ContactKeyLookup.Recipient],
        offered: Bool
    ) -> EncryptionPlan {
        let infos = emails.map { known[$0] }
        let missing = emails.enumerated().filter { infos[$0.offset]?.key == nil }.map(\.element)
        let withKey = emails.count - missing.count
        var plan = EncryptionPlan()
        switch mode {
        case .on:
            plan.encrypt = true
            if missing.isEmpty == false { plan.blocked = .missing(missing) }
        case .off:
            break
        case .auto:
            guard offered, emails.isEmpty == false else { break }
            plan.encrypt = missing.isEmpty && infos.contains { $0?.encrypt == "never" } == false
            if plan.encrypt == false, withKey > 0, missing.isEmpty == false {
                plan.partial = missing
                if infos.contains(where: { $0?.encrypt == "always" }) {
                    plan.blocked = .partial(missing)
                }
            }
        }
        return plan
    }
}

extension ComposeModel {
    /// Whether encryption can be offered at all: a server with it and keys
    /// set up for this user, opened or not.
    public var offersEncryption: Bool {
        switch encryption?.state {
        case .unlocked, .locked: true
        default: false
        }
    }

    /// Every address on the message, lowercased, in order, once.
    public var recipientEmails: [String] {
        var seen: Set<String> = []
        return allRecipients.map { $0.email.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { $0.isEmpty == false && seen.insert($0).inserted }
    }

    /// The web's `#plan()`, OpenPGP only.
    public var encryptionPlan: EncryptionPlan {
        EncryptionPlan.decide(
            mode: encryptionMode, emails: recipientEmails, infos: recipientKeys,
            offered: offersEncryption)
    }

    /// The lock: on, then off, then on, starting from what automatic chose.
    public func toggleEncryption() {
        switch encryptionMode {
        case .auto: encryptionMode = encryptionPlan.encrypt ? .off : .on
        case .on: encryptionMode = .off
        case .off: encryptionMode = .on
        }
    }

    /// A recipient's rule, saved for future mail too. The message goes back
    /// to automatic, which with the new rule does what was just chosen.
    /// - Returns: False when the server did not keep it.
    @discardableResult
    public func setEncryption(_ rule: RecipientEncryption, for email: String) async -> Bool {
        do {
            var builder = RequestBuilder(session: try await client.session())
            let call = builder.add(
                RecipientPolicySet(email: email.lowercased(), encrypt: rule.rawValue))
            let kept = try await client.send(builder).result(of: call)
            recipientKeys[email.lowercased()]?.encrypt = kept.encrypt
            encryptionMode = .auto
            return true
        } catch {
            return false
        }
    }

    /// Looks the recipients' keys up a moment after the addresses settle:
    /// the server asks the address's domain and key servers for unknown ones.
    func scheduleKeyLookup(after delay: Duration = .milliseconds(600)) {
        keyLookupTask?.cancel()
        guard encryption != nil else { return }
        keyLookupTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard Task.isCancelled == false else { return }
            await self?.lookUpKeys()
        }
    }

    func lookUpKeys() async {
        guard let encryption else { return }
        if encryption.state == .unknown { await encryption.refresh() }
        guard offersEncryption, let identity = selectedIdentity else { return }
        let wanted = recipientEmails.filter { recipientKeys[$0] == nil }
        guard wanted.isEmpty == false else { return }
        do {
            var builder = RequestBuilder(session: try await client.session())
            let call = builder.add(
                ContactKeyLookup(
                    accountID: identity.accountID, emails: Array(wanted.prefix(50)),
                    from: identity.address.email,
                    lookup: true))
            let result = try await client.send(builder).result(of: call)
            for recipient in result.recipients {
                recipientKeys[recipient.email.lowercased()] = recipient
            }
        } catch {
            // No answer is no keys: the composer behaves as it always did.
        }
    }
}

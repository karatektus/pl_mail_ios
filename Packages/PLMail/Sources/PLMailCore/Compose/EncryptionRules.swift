import Foundation
import JMAPKit

/// How the person wants mail encrypted and signed, from Settings on the server
/// (``ServerPreferences`` mirrors it here). The server does what it can to the
/// mail it builds; mail sealed on this device has to follow the same choices.
public struct EncryptionRules: Sendable, Hashable {
    /// The subject travels inside the encryption, and "..." outside.
    public var protectsSubject = true
    /// The public key goes along as a file.
    public var attachesPublicKey = false
    /// Mail nobody can be reached encrypted for is signed all the same.
    public var signsPlainMail = false
    /// Mail only some recipients could get encrypted does not go at all.
    public var blocksPartialEncryption = false

    public init() {}

    init(_ preferences: Preferences) {
        protectsSubject = preferences.protectSubject
        attachesPublicKey = preferences.attachPublicKey
        signsPlainMail = preferences.signPlainMail
        blocksPartialEncryption = preferences.blockPartialEncryption
    }

    private static let key = "plmail.compose.encryptionRules"

    /// The rules as last heard from the server, its own defaults until then.
    init(defaults: UserDefaults) {
        guard let kept = defaults.dictionary(forKey: Self.key) as? [String: Bool] else { return }
        protectsSubject = kept["protectSubject"] ?? protectsSubject
        attachesPublicKey = kept["attachPublicKey"] ?? attachesPublicKey
        signsPlainMail = kept["signPlainMail"] ?? signsPlainMail
        blocksPartialEncryption = kept["blockPartialEncryption"] ?? blocksPartialEncryption
    }

    func keep(in defaults: UserDefaults) {
        defaults.set(
            [
                "protectSubject": protectsSubject, "attachPublicKey": attachesPublicKey,
                "signPlainMail": signsPlainMail, "blockPartialEncryption": blocksPartialEncryption,
            ], forKey: Self.key)
    }
}

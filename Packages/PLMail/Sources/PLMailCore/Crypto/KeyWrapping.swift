import CommonCrypto
import CryptoKit
import Foundation

/// plMail's key wrapping: `v1.<iv>.<ciphertext>`, both base64, AES-256-GCM
/// with the purpose string as associated data (the server's
/// `docs/CLIENT_DEVELOPMENT.md`, "End-to-end encryption").
public enum KeyWrapping {
    public enum Failure: Error, Equatable {
        case malformed
        /// The wrapping does not open with this key: a wrong secret.
        case doesNotOpen
    }

    public static func open(
        _ wrapped: String, with key: [UInt8], purpose: String
    ) throws(Failure) -> [UInt8] {
        let parts = wrapped.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "v1",
            let iv = Data(base64Encoded: String(parts[1])), iv.count == 12,
            let sealed = Data(base64Encoded: String(parts[2])), sealed.count >= 16,
            let nonce = try? AES.GCM.Nonce(data: iv),
            let box = try? AES.GCM.SealedBox(
                nonce: nonce, ciphertext: sealed.dropLast(16), tag: sealed.suffix(16))
        else { throw .malformed }
        guard
            let clear = try? AES.GCM.open(
                box, using: SymmetricKey(data: key), authenticating: Data(purpose.utf8))
        else { throw .doesNotOpen }
        return [UInt8](clear)
    }

    public static func seal(_ clear: [UInt8], with key: [UInt8], purpose: String) throws -> String {
        let box = try AES.GCM.seal(
            clear, using: SymmetricKey(data: key), authenticating: Data(purpose.utf8))
        let iv = Data(box.nonce).base64EncodedString()
        return "v1.\(iv).\((box.ciphertext + box.tag).base64EncodedString())"
    }

    /// The key that opens the user keys: PBKDF2-SHA256 of the secret (NFC,
    /// UTF-8), then HKDF-SHA256 with `info`.
    public static func wrapKey(
        secret: String, salt: String, iterations: Int, info: String
    ) -> [UInt8]? {
        guard let saltBytes = Data(base64Encoded: salt), iterations > 0 else { return nil }
        let password = Array(secret.precomposedStringWithCanonicalMapping.utf8)
        var master = [UInt8](repeating: 0, count: 32)
        let status = password.withUnsafeBufferPointer { passwordBytes in
            saltBytes.withUnsafeBytes { saltPointer in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    passwordBytes.baseAddress.map {
                        UnsafeRawPointer($0).assumingMemoryBound(to: CChar.self)
                    },
                    password.count,
                    saltPointer.bindMemory(to: UInt8.self).baseAddress, saltBytes.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(iterations), &master,
                    master.count)
            }
        }
        guard status == kCCSuccess else { return nil }
        let derived = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: master), salt: Data(), info: Data(info.utf8),
            outputByteCount: 32)
        return derived.withUnsafeBytes { [UInt8]($0) }
    }
}

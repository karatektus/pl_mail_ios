import Foundation
import PGPKit

/// An encrypted message, opened on the device. Held in memory only: the
/// point of end-to-end encryption is that the plaintext is nowhere else.
public struct OpenedMail: Sendable, Equatable {
    public enum Signature: Sendable, Hashable {
        case none
        /// Signed by the sender's known key (or one of the user's own).
        case verified
        /// Signed by a key plMail does not know for the sender.
        case unknownKey
        /// Signed, and the signature does not hold: changed on the way.
        case invalid
    }

    public struct Attachment: Sendable, Equatable, Identifiable {
        public var id: String
        public var name: String
        public var type: String
        public var data: Data
        public var contentID: String?
        public var isInline: Bool
    }

    /// From the protected headers; nil when the sender did not protect them.
    public var subject: String?
    public var html: String?
    public var text: String?
    public var attachments: [Attachment]
    public var signature: Signature

    public static func == (lhs: OpenedMail, rhs: OpenedMail) -> Bool {
        lhs.subject == rhs.subject && lhs.html == rhs.html && lhs.text == rhs.text
            && lhs.signature == rhs.signature
            && lhs.attachments.map(\.id) == rhs.attachments.map(\.id)
    }
}

public enum EncryptedMail {
    public enum Failure: Error, Equatable {
        /// Not a PGP message plMail can find in this mail.
        case notEncrypted
        /// None of the keys on this device opens it.
        case noKey
        /// It opens, but was changed on the way.
        case damaged
        case unsupported(String)
    }

    /// Opens a whole RFC 5322 message: PGP/MIME (RFC 3156) or an inline PGP
    /// block in the text.
    public static func open(
        _ raw: Data, keys: [SecretKey], signers: [PublicKey]
    ) throws(Failure) -> OpenedMail {
        let outer = MIMEEntity(raw)
        guard let ciphertext = ciphertext(in: outer) else { throw .notEncrypted }
        let decrypted: DecryptedMessage
        do {
            decrypted = try OpenPGP.decrypt(ciphertext.bytes, with: keys, signers: signers)
        } catch PGPError.noMatchingKey {
            throw .noKey
        } catch PGPError.integrity {
            throw .damaged
        } catch {
            throw .unsupported("\(error)")
        }
        let signature: OpenedMail.Signature =
            switch decrypted.signature {
            case .none: .none
            case .valid: .verified
            case .unknownKey: .unknownKey
            case .invalid: .invalid
            }
        guard ciphertext.isMIME else {
            return OpenedMail(
                subject: nil, html: nil, text: String(decoding: decrypted.data, as: UTF8.self),
                attachments: [], signature: signature)
        }
        return read(MIMEEntity(Data(decrypted.data)), signature: signature)
    }

    private static func ciphertext(in entity: MIMEEntity) -> (bytes: [UInt8], isMIME: Bool)? {
        if entity.mediaType == "multipart/encrypted" {
            guard
                let payload = entity.parts.first(where: {
                    $0.mediaType == "application/octet-stream"
                })
            else { return nil }
            let text = String(decoding: payload.body, as: UTF8.self)
            if text.contains("-----BEGIN PGP MESSAGE-----") {
                return (try? Armor.decode(text)).map { ($0, true) }
            }
            return ([UInt8](payload.body), true)
        }
        for leaf in entity.leaves where leaf.mediaType.hasPrefix("text/") {
            guard let text = leaf.text,
                let start = text.range(of: "-----BEGIN PGP MESSAGE-----"),
                let end = text.range(
                    of: "-----END PGP MESSAGE-----", range: start.upperBound..<text.endIndex)
            else { continue }
            if let bytes = try? Armor.decode(String(text[start.lowerBound..<end.upperBound])) {
                return (bytes, false)
            }
        }
        for part in entity.parts {
            if let found = ciphertext(in: part) { return found }
        }
        return nil
    }

    /// The inner entity: its protected subject, the body to show, and every
    /// other part as an attachment.
    static func read(_ inner: MIMEEntity, signature: OpenedMail.Signature) -> OpenedMail {
        let isProtected = inner.parameters["protected-headers"] != nil
        var html: String?
        var text: String?
        var attachments: [OpenedMail.Attachment] = []
        for (index, leaf) in inner.leaves.enumerated() {
            let disposition = leaf.disposition
            let isAttachment =
                disposition == "attachment" || (leaf.filename != nil && leaf.contentID == nil)
            if isAttachment == false, leaf.mediaType == "text/html", html == nil {
                html = leaf.text
            } else if isAttachment == false, leaf.mediaType == "text/plain", text == nil {
                text = leaf.text
            } else if leaf.mediaType == "application/pgp-signature" {
                continue
            } else {
                attachments.append(
                    OpenedMail.Attachment(
                        id: "\(index)", name: leaf.filename ?? "Attachment", type: leaf.mediaType,
                        data: leaf.body, contentID: leaf.contentID,
                        isInline: leaf.contentID != nil && disposition != "attachment"))
            }
        }
        return OpenedMail(
            subject: isProtected ? inner.header("Subject") : nil, html: html, text: text,
            attachments: attachments, signature: signature)
    }
}

/// Where opening one encrypted message stands, for the reader.
public enum MessageEncryption: Sendable, Hashable {
    case opening
    /// Opened; the body on the snapshot is the plaintext.
    case opened(OpenedMail.Signature)
    /// This device has no keys yet: unlock in Settings.
    case locked
    /// The user never set up encryption; the web sets it up.
    case notSetUp
    /// None of the user's keys opens it.
    case noKey
    /// It does not open: changed on the way, or not readable.
    case failed
}

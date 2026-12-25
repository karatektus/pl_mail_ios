import Foundation
import PGPKit
import SMIMEKit

/// Builds an end-to-end encrypted message on the device: the inner MIME
/// entity, signed and encrypted with OpenPGP, inside a PGP/MIME message
/// (RFC 3156) ready for `Email/import`.
///
/// Built the way the web's `assets/crypto/mime.js` and the Android app build
/// it, so a message from the phone and one from a browser look the same to
/// whoever opens them: CRLF line ends, every leaf base64,
/// `multipart/alternative` for text and HTML, `multipart/mixed` for files,
/// and the protected headers of RFC 9788 on top (Subject, From, To, Cc, with
/// `protected-headers="v1"` on the first Content-Type). The subject outside
/// is then `...`. Encrypted to every recipient and the sender's own key,
/// signed inside, uncompressed; with Bcc recipients the key ids are hidden.
public enum OutgoingMail {
    public struct Address: Sendable, Hashable {
        public var email: String
        public var name: String?

        public init(email: String, name: String? = nil) {
            self.email = email
            self.name = name
        }
    }

    public struct File: Sendable {
        public var name: String
        public var type: String
        public var data: Data
        /// Set for an image the HTML shows by `cid:`.
        public var contentID: String?

        public init(name: String, type: String, data: Data, contentID: String? = nil) {
            self.name = name
            self.type = type
            self.data = data
            self.contentID = contentID
        }

        /// The sender's public key as a file, named as every OpenPGP program
        /// names it.
        static func publicKey(_ armored: String, fingerprint: String) -> File {
            File(
                name: "OpenPGP_0x\(fingerprint.suffix(16).uppercased()).asc",
                type: "application/pgp-keys", data: Data(armored.utf8))
        }
    }

    public struct Content: Sendable {
        public var from: Address
        public var to: [Address] = []
        public var cc: [Address] = []
        public var bcc: [Address] = []
        /// On the outside only: it says where to answer, and is no secret.
        public var replyTo: [Address] = []
        public var subject = ""
        public var html: String?
        public var text = ""
        public var files: [File] = []
        public var messageID: String
        public var date = Date.now
        public var inReplyTo: [String] = []
        public var references: [String] = []
        /// Whether encryption hides the subject too. Signed mail is readable
        /// anyway and always carries it outside.
        public var protectsSubject = true

        public init(from: Address, messageID: String) {
            self.from = from
            self.messageID = messageID
        }
    }

    public static let protectedSubject = "..."
    private static let crlf = "\r\n"

    /// The whole message, encrypted to `recipients` and the signer's own key.
    public static func seal(
        _ content: Content, to recipients: [PublicKey], signer: SecretKey
    ) throws -> Data {
        let inner = content.protectsSubject ? entity(content) : body(content)
        let armored = try OpenPGP.encrypt(
            Array(inner.utf8), to: recipients + [signer.publicKey], signedBy: signer,
            hideRecipients: content.bcc.isEmpty == false, date: content.date)
        return Data(envelope(content, armored: armored).utf8)
    }

    /// The same with S/MIME, as the web's `assets/crypto/smime.js` does it:
    /// signed inside, then an envelope for `recipients` and the signer.
    public static func seal(
        _ content: Content, to recipients: [Certificate], signer: SMIMEIdentity
    ) throws -> Data {
        let signed = try signedEntity(
            content.protectsSubject ? entity(content) : body(content), as: signer,
            date: content.date)
        let envelope = try CMSEnvelope.seal(
            Array(signed.utf8), to: recipients + [signer.certificate])
        let lines =
            outerHeaders(content) + [
                "Content-Type: application/pkcs7-mime; smime-type=enveloped-data;\(crlf) name=\"smime.p7m\"",
                "Content-Transfer-Encoding: base64",
                "Content-Disposition: attachment; filename=\"smime.p7m\"",
                "",
                base64Lines(Data(envelope)),
                "",
            ]
        return Data(lines.joined(separator: crlf).utf8)
    }

    /// The whole message, readable, beside an OpenPGP signature over it.
    public static func sign(_ content: Content, as signer: SecretKey) throws -> Data {
        let inner = withoutLastBreak(body(content))
        let signature = try OpenPGP.sign(Array(inner.utf8), by: signer, date: content.date)
        let boundary = newBoundary()
        let entity = [
            "Content-Type: multipart/signed; protocol=\"application/pgp-signature\";\(crlf) micalg=pgp-sha256; boundary=\"\(boundary)\"",
            "",
            "This is an OpenPGP/MIME signed message (RFC 4880 and 3156)",
            "--\(boundary)",
            inner,
            "--\(boundary)",
            "Content-Type: application/pgp-signature; name=\"signature.asc\"",
            "Content-Description: OpenPGP digital signature",
            "Content-Disposition: attachment; filename=\"signature.asc\"",
            "",
            normalised(signature).trimmingCharacters(in: .whitespacesAndNewlines),
            "",
            "--\(boundary)--",
            "",
        ]
        return readable(content, entity.joined(separator: crlf))
    }

    /// The same beside an S/MIME signature.
    public static func sign(_ content: Content, as signer: SMIMEIdentity) throws -> Data {
        readable(content, try signedEntity(body(content), as: signer, date: content.date))
    }

    private static func readable(_ content: Content, _ entity: String) -> Data {
        let headers = outerHeaders(content, subject: encodedText(content.subject))
        return Data((headers.joined(separator: crlf) + crlf + entity).utf8)
    }

    /// The line break before a delimiter is the delimiter's, so it must not be
    /// among the signed bytes.
    private static func withoutLastBreak(_ entity: String) -> String {
        entity.hasSuffix(crlf) ? String(entity.dropLast()) : entity
    }

    private static func signedEntity(
        _ entity: String, as signer: SMIMEIdentity, date: Date
    ) throws -> String {
        let inner = withoutLastBreak(entity)
        let signature = try CMSSignature.sign(Array(inner.utf8), as: signer, date: date)
        let boundary = newBoundary()
        return [
            "Content-Type: multipart/signed; protocol=\"application/pkcs7-signature\";\(crlf) micalg=sha-256; boundary=\"\(boundary)\"",
            "",
            "This is a cryptographically signed message in MIME format.",
            "",
            "--\(boundary)",
            inner,
            "--\(boundary)",
            "Content-Type: application/pkcs7-signature; name=\"smime.p7s\"",
            "Content-Transfer-Encoding: base64",
            "Content-Disposition: attachment; filename=\"smime.p7s\"",
            "",
            base64Lines(Data(signature)),
            "--\(boundary)--",
            "",
        ].joined(separator: crlf)
    }

    /// A Message-ID on the sender's domain.
    public static func messageID(for address: String) -> String {
        let domain = address.split(separator: "@").last.map(String.init) ?? "plmail.invalid"
        return "<\(UUID().uuidString.lowercased())@\(domain)>"
    }

    // MARK: - The entity

    static func entity(_ content: Content) -> String {
        let whole = body(content)
        guard let split = whole.range(of: crlf + crlf) else { return whole }
        var headers: [String] = []
        if content.subject.trimmingCharacters(in: .whitespaces).isEmpty == false {
            headers.append("Subject: \(encodedText(content.subject))")
        }
        headers.append("From: \(content.from.email.lowercased())")
        if let to = addressList(content.to.map { $0.email.lowercased() }) {
            headers.append("To: \(to)")
        }
        if let cc = addressList(content.cc.map { $0.email.lowercased() }) {
            headers.append("Cc: \(cc)")
        }
        let ownHeaders = String(whole[..<split.lowerBound])
        var lines = ownHeaders.components(separatedBy: crlf)
        lines[0] += "; protected-headers=\"v1\""
        return (headers + lines).joined(separator: crlf) + String(whole[split.lowerBound...])
    }

    private static func body(_ content: Content) -> String {
        let text = leaf("text/plain; charset=utf-8", Data(normalised(content.text).utf8))
        let inline = content.files.filter { $0.contentID != nil }
        var files = content.files.filter { $0.contentID == nil }
        var readable = text
        if let html = content.html,
            html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        {
            var htmlPart = leaf("text/html; charset=utf-8", Data(normalised(html).utf8))
            if inline.isEmpty == false {
                htmlPart = multipart(
                    "related",
                    [htmlPart]
                        + inline.map {
                            leaf(
                                $0.type, $0.data,
                                extra: [
                                    "Content-ID: <\($0.contentID ?? "")>",
                                    "Content-Disposition: inline",
                                ])
                        }, extra: "type=\"text/html\"")
            }
            readable = multipart("alternative", [text, htmlPart])
        } else {
            // An inline image with no HTML to show it goes as an attachment.
            files = content.files
        }
        guard files.isEmpty == false else { return readable }
        return multipart(
            "mixed",
            [readable]
                + files.map { file in
                    let (name, filename) = fileParameters(file.name)
                    return leaf(
                        "\(file.type); \(name)", file.data,
                        extra: ["Content-Disposition: attachment; \(filename)"])
                })
    }

    private static func leaf(_ type: String, _ data: Data, extra: [String] = []) -> String {
        (["Content-Type: \(type)"] + extra + [
            "Content-Transfer-Encoding: base64", "", base64Lines(data),
        ])
        .joined(separator: crlf)
    }

    private static func multipart(
        _ subtype: String, _ parts: [String], extra: String? = nil
    ) -> String {
        let boundary = newBoundary()
        var lines = [
            "Content-Type: multipart/\(subtype); boundary=\"\(boundary)\"\(extra.map { "; \($0)" } ?? "")",
            "",
        ]
        for part in parts {
            lines.append("--\(boundary)")
            lines.append(part)
        }
        lines.append("--\(boundary)--")
        lines.append("")
        return lines.joined(separator: crlf)
    }

    private static func base64Lines(_ data: Data) -> String {
        let encoded = data.base64EncodedString()
        guard encoded.isEmpty == false else { return "" }
        return stride(from: 0, to: encoded.count, by: 76).map { start in
            let begin = encoded.index(encoded.startIndex, offsetBy: start)
            let end =
                encoded.index(begin, offsetBy: 76, limitedBy: encoded.endIndex) ?? encoded.endIndex
            return String(encoded[begin..<end])
        }.joined(separator: crlf)
    }

    private static func normalised(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\n", with: crlf)
    }

    private static func fileParameters(_ name: String) -> (String, String) {
        let clean = String(name.map { "\r\n\"\\".contains($0) ? "_" : $0 })
        if clean.unicodeScalars.allSatisfy({ (0x20...0x7E).contains($0.value) }) {
            return ("name=\"\(clean)\"", "filename=\"\(clean)\"")
        }
        let allowed = CharacterSet.alphanumerics.intersection(
            .init(charactersIn: Unicode.Scalar(0)..<Unicode.Scalar(0x80))
        )
        .union(.init(charactersIn: "-._~"))
        let encoded = clean.addingPercentEncoding(withAllowedCharacters: allowed) ?? clean
        return ("name*=utf-8''\(encoded)", "filename*=utf-8''\(encoded)")
    }

    // MARK: - The envelope

    private static func newBoundary() -> String {
        "----=_plmail_\(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased())"
    }

    /// What plMail files the draft by: addresses, date and threading, and a
    /// subject, which gives nothing away where it is protected.
    private static func outerHeaders(_ content: Content, subject: String? = nil) -> [String] {
        let subject =
            subject ?? (content.protectsSubject ? protectedSubject : encodedText(content.subject))
        var lines = ["From: \(address(content.from))"]
        if let to = addressList(content.to.map(address)) { lines.append("To: \(to)") }
        if let cc = addressList(content.cc.map(address)) { lines.append("Cc: \(cc)") }
        if let bcc = addressList(content.bcc.map(address)) { lines.append("Bcc: \(bcc)") }
        if let replyTo = addressList(content.replyTo.map(address)) {
            lines.append("Reply-To: \(replyTo)")
        }
        lines.append("Subject: \(subject)")
        lines.append("Date: \(rfc5322Date(content.date))")
        lines.append("Message-ID: \(content.messageID)")
        if content.inReplyTo.isEmpty == false {
            lines.append("In-Reply-To: \(content.inReplyTo.joined(separator: " "))")
        }
        if content.references.isEmpty == false {
            lines.append("References: \(folded(content.references, " "))")
        }
        lines.append("MIME-Version: 1.0")
        return lines
    }

    private static func envelope(_ content: Content, armored: String) -> String {
        let boundary = newBoundary()
        let lines =
            outerHeaders(content) + [
                "Content-Type: multipart/encrypted; protocol=\"application/pgp-encrypted\";\(crlf) boundary=\"\(boundary)\"",
                "",
                "This is an OpenPGP/MIME encrypted message (RFC 4880 and 3156)",
                "--\(boundary)",
                "Content-Type: application/pgp-encrypted",
                "Content-Description: PGP/MIME version identification",
                "",
                "Version: 1",
                "",
                "--\(boundary)",
                "Content-Type: application/octet-stream; name=\"encrypted.asc\"",
                "Content-Description: OpenPGP encrypted message",
                "Content-Disposition: inline; filename=\"encrypted.asc\"",
                "",
                normalised(armored).trimmingCharacters(in: .whitespacesAndNewlines),
                "",
                "--\(boundary)--",
                "",
            ]
        return lines.joined(separator: crlf)
    }

    private static func address(_ address: Address) -> String {
        let email = address.email.trimmingCharacters(in: .whitespaces)
        guard let name = address.name?.trimmingCharacters(in: .whitespaces), name.isEmpty == false,
            name != email
        else { return email }
        let ascii = name.unicodeScalars.allSatisfy { (0x20...0x7E).contains($0.value) }
        let shown =
            ascii
            ? "\"\(name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\""
            : encodedText(name)
        return "\(shown) <\(email)>"
    }

    private static func addressList(_ addresses: [String]) -> String? {
        addresses.isEmpty ? nil : folded(addresses, ", ")
    }

    private static func folded(_ items: [String], _ separator: String) -> String {
        var out = ""
        var line = 0
        for (index, item) in items.enumerated() {
            if index > 0 {
                if line + separator.count + item.count > 76 {
                    out += separator.trimmingCharacters(in: .whitespaces) + crlf + " "
                    line = 1
                } else {
                    out += separator
                    line += separator.count
                }
            }
            out += item
            line += item.count
        }
        return out
    }

    /// RFC 2047 B words for text that is not plain ASCII, 45 bytes a word.
    static func encodedText(_ value: String) -> String {
        let text = value.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(
            of: "\n", with: " "
        )
        .trimmingCharacters(in: .whitespaces)
        if text.unicodeScalars.allSatisfy({ (0x20...0x7E).contains($0.value) }) { return text }
        var words: [String] = []
        var chunk = ""
        for character in text {
            if (chunk + String(character)).utf8.count > 45 {
                words.append(chunk)
                chunk = ""
            }
            chunk.append(character)
        }
        words.append(chunk)
        return words.map { "=?UTF-8?B?\(Data($0.utf8).base64EncodedString())?=" }.joined(
            separator: crlf + " ")
    }

    private static func rfc5322Date(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        return formatter.string(from: date)
    }
}

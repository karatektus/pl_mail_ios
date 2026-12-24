import Foundation
import JMAPKit
import PGPKit
import Testing

@testable import PLMailCore

/// A message built the way plMail's web builds one (its mime.js and
/// openpgp.js, Tools/pgp-vectors/make-mail.mjs), opened with the keyring the
/// web made for the same seeded user.
@Suite("Encrypted mail")
struct EncryptedMailTests {
    private func fixture(_ name: String, _ ext: String) throws -> Data {
        try Fixture.data("\(name).\(ext)")
    }

    private func addressKey() throws -> (SecretKey, PublicKey) {
        let keyring = try JSONDecoder().decode(Keyring.self, from: try fixture("keyring", "json"))
        let kdf = try #require(keyring.rootKdf)
        let salt = try #require(kdf.salt)
        let wrapKey = try #require(
            KeyWrapping.wrapKey(
                secret: "e2e@plmail.test", salt: salt, iterations: kdf.iterations,
                info: "plmail/user-key-wrap"))
        let wrapped = try #require(keyring.userKeys.first).wrapped
        let userKey = try KeyWrapping.open(wrapped, with: wrapKey, purpose: "plmail/user-key")
        let entry = try #require(keyring.addressKeys.first)
        let token = try KeyWrapping.open(
            entry.token, with: userKey, purpose: "plmail/address-key-token")
        var key = try SecretKey(armored: entry.privateKey)
        try key.unlock(passphrase: String(decoding: token, as: UTF8.self))
        return (key, try PublicKey(armored: entry.publicKey))
    }

    @Test("The web's PGP/MIME opens: protected subject, both bodies, own signature")
    func web() throws {
        let (key, publicKey) = try addressKey()
        let opened = try EncryptedMail.open(
            try fixture("encrypted-by-web", "eml"), keys: [key], signers: [publicKey])
        #expect(opened.subject == "Secret plans")
        #expect(opened.text?.contains("Only the two of us can read this.") == true)
        #expect(opened.html?.contains("<p>Only the two of us can read this.</p>") == true)
        #expect(opened.signature == .verified)
        #expect(opened.attachments.isEmpty)
    }

    @Test("Without the sender's key the signature is unknown, not verified")
    func unknownSigner() throws {
        let (key, _) = try addressKey()
        let opened = try EncryptedMail.open(
            try fixture("encrypted-by-web", "eml"), keys: [key], signers: [])
        #expect(opened.signature == .unknownKey)
    }

    @Test("No key on the device, no plaintext")
    func noKey() throws {
        let raw = try fixture("encrypted-by-web", "eml")
        #expect(throws: EncryptedMail.Failure.noKey) {
            try EncryptedMail.open(raw, keys: [], signers: [])
        }
    }

    @Test("Plain mail is not mistaken for encrypted")
    func plain() {
        let raw = Data("Subject: hi\r\nContent-Type: text/plain\r\n\r\nHello\r\n".utf8)
        #expect(throws: EncryptedMail.Failure.notEncrypted) {
            try EncryptedMail.open(raw, keys: [], signers: [])
        }
    }

    @Test("MIME: quoted-printable, encoded words, RFC 2231 names, nested parts")
    func mime() {
        let raw = """
            Subject: =?UTF-8?B?SMOkbGxv?= =?UTF-8?Q?_W=C3=B6rld?=
            Content-Type: multipart/mixed; protected-headers="v1"; boundary="b1"

            --b1
            Content-Type: multipart/alternative; boundary=b2

            --b2
            Content-Type: text/plain; charset=iso-8859-1
            Content-Transfer-Encoding: quoted-printable

            Gr=FC=DFe, so=
             lang
            --b2
            Content-Type: text/html; charset=utf-8

            <b>Hi</b>
            --b2--
            --b1
            Content-Type: application/pdf
            Content-Disposition: attachment; filename*=utf-8''R%C3%A9sum%C3%A9.pdf
            Content-Transfer-Encoding: base64

            JVBERi0=
            --b1--
            """
        let opened = EncryptedMail.read(MIMEEntity(Data(raw.utf8)), signature: .none)
        #expect(opened.subject == "Hällo Wörld")
        #expect(opened.text == "Grüße, so lang")
        #expect(opened.html == "<b>Hi</b>")
        #expect(opened.attachments.map(\.name) == ["Résumé.pdf"])
        #expect(opened.attachments.first?.data == Data("%PDF-".utf8))
    }

    @Test("What the app seals opens: protected subject, bodies, files, signature")
    func sealRoundTrip() throws {
        let (key, publicKey) = try addressKey()
        var content = OutgoingMail.Content(
            from: .init(email: "mailbox@e2e.test", name: "E2E Mailbox"), messageID: "<x@e2e.test>")
        content.to = [.init(email: "Mailbox@E2E.test", name: "Jörg Öster")]
        content.replyTo = [.init(email: "office@e2e.test", name: "Office")]
        content.subject = "Grüße aus dem Zug, ein ganz langer Betreff der umbrochen werden muss"
        content.text = "Hallo\nzusammen"
        content.html = "<p>Hallo</p><img src=\"cid:pic@plmail\">"
        content.files = [
            .init(name: "Résumé.pdf", type: "application/pdf", data: Data("%PDF-1".utf8)),
            .init(
                name: "pic.png", type: "image/png", data: Data([1, 2, 3]), contentID: "pic@plmail"),
        ]
        let sealed = try OutgoingMail.seal(content, to: [publicKey], signer: key)
        let raw = String(decoding: sealed, as: UTF8.self)
        #expect(raw.contains("Subject: ...\r\n"))
        #expect(raw.contains("\r\nReply-To: \"Office\" <office@e2e.test>\r\n"))
        #expect(raw.contains("Grüße") == false)
        #expect(raw.contains("multipart/encrypted"))

        let opened = try EncryptedMail.open(sealed, keys: [key], signers: [publicKey])
        #expect(opened.subject == content.subject)
        #expect(opened.text == "Hallo\r\nzusammen")
        #expect(opened.html == content.html)
        #expect(opened.signature == .verified)
        #expect(opened.attachments.filter { $0.isInline == false }.map(\.name) == ["Résumé.pdf"])
        #expect(opened.attachments.first { $0.contentID == "pic@plmail" }?.isInline == true)

        if let directory = ProcessInfo.processInfo.environment["PGP_EXPORT_DIR"] {
            try sealed.write(
                to: URL(fileURLWithPath: directory).appending(path: "sealed-by-app.eml"))
        }
    }
}

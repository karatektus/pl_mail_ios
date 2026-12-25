import Foundation
import JMAPKit
import SMIMEKit
import Testing

@testable import PGPKit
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

    // MARK: - S/MIME

    /// The certificates SMIMEKit is tested with.
    private func smimeFixture(_ name: String) throws -> Data {
        try Fixture.data("../../SMIMEKitTests/Fixtures/\(name)")
    }

    private func identity() throws -> SMIMEIdentity {
        try SMIMEIdentity(
            certificate: String(decoding: try smimeFixture("own.pem"), as: UTF8.self), chain: "",
            pkcs8: [UInt8](try smimeFixture("own.pkcs8")))
    }

    private func enveloped(_ name: String) throws -> Data {
        let body = try smimeFixture("\(name).der").base64EncodedString(
            options: .lineLength76Characters)
        return Data(
            """
            Subject: ...
            Content-Type: application/pkcs7-mime; smime-type=enveloped-data; name="smime.p7m"
            Content-Transfer-Encoding: base64

            \(body)
            """.utf8)
    }

    @Test("S/MIME from another mail program opens, unsigned")
    func smimeOpens() throws {
        let opened = try EncryptedMail.open(
            try enveloped("streamed"), keys: [], signers: [], identities: [try identity()])
        #expect(opened.text?.contains("The plan is in the cellar.") == true)
        #expect(opened.signature == .none)
    }

    @Test("Why S/MIME does not open: no certificate, not this one, a cipher too strange")
    func smimeFailures() throws {
        let raw = try enveloped("aes256")
        #expect(throws: EncryptedMail.Failure.noCertificate) {
            try EncryptedMail.open(raw, keys: [], signers: [])
        }
        let own = try identity()
        let other = try enveloped("other")
        #expect(throws: EncryptedMail.Failure.noKey) {
            try EncryptedMail.open(other, keys: [], signers: [], identities: [own])
        }
        let camellia = try enveloped("camellia")
        #expect(throws: EncryptedMail.Failure.unsupportedCipher) {
            try EncryptedMail.open(camellia, keys: [], signers: [], identities: [own])
        }
    }

    @Test("What the app seals with S/MIME opens: subject, bodies, files, signature")
    func smimeRoundTrip() throws {
        let own = try identity()
        let contact = try #require(
            Certificate.all(
                pem: String(decoding: try smimeFixture("contact.pem"), as: UTF8.self)
            ).first)
        var content = OutgoingMail.Content(
            from: .init(email: "mailbox@e2e.test"), messageID: "<1@e2e.test>")
        content.to = [.init(email: "sender@e2e.test")]
        content.subject = "Pläne"
        content.text = "Hello\n"
        content.html = "<p>Hello</p>"
        content.files = [.init(name: "a.txt", type: "text/plain", data: Data("abc".utf8))]
        let raw = try OutgoingMail.seal(content, to: [contact], signer: own)
        #expect(String(decoding: raw, as: UTF8.self).contains("Pläne") == false)

        let opened = try EncryptedMail.open(raw, keys: [], signers: [], identities: [own])
        #expect(opened.subject == "Pläne")
        #expect(opened.text == "Hello\r\n")
        #expect(opened.html == "<p>Hello</p>")
        #expect(opened.attachments.map(\.name) == ["a.txt"])
        #expect(opened.signature == .unchecked)
        #expect(opened.signer?.certificate == own.certificate)
        if let path = ProcessInfo.processInfo.environment["PLMAIL_SMIME_OUT"] {
            // For another mail program to open: see Tools/smime-vectors.
            try raw.write(to: URL(filePath: path))
        }
    }

    // MARK: - Signed only

    private func letter() -> OutgoingMail.Content {
        var content = OutgoingMail.Content(
            from: .init(email: "mailbox@e2e.test"), messageID: "<1@e2e.test>")
        content.to = [.init(email: "sender@e2e.test")]
        content.subject = "Pläne"
        content.text = "Hello\n"
        return content
    }

    @Test("Signed with OpenPGP: readable, and the signature holds over exactly its part")
    func signsOpenPGP() throws {
        let (key, publicKey) = try addressKey()
        let raw = try OutgoingMail.sign(letter(), as: key)
        let entity = MIMEEntity(raw)
        #expect(entity.mediaType == "multipart/signed")
        #expect(entity.header("Subject") == "Pläne")
        let boundary = try #require(entity.parameters["boundary"])
        let signed = try #require(MIMEEntity.firstPart(of: raw, boundary: boundary))
        let armored = try #require(entity.parts.last?.text)
        let packet = try #require(try Packet.parse(try Armor.decode(armored)).first)
        let signature = try Signature(body: packet.body)
        let holds = publicKey.verificationKeys.contains {
            signature.verify(document: [UInt8](signed), with: $0)
        }
        #expect(holds)
        #expect(EncryptedMail.read(entity, signature: .none).text == "Hello\r\n")

        if let directory = ProcessInfo.processInfo.environment["PGP_EXPORT_DIR"] {
            // For another OpenPGP program to check.
            try raw.write(to: URL(fileURLWithPath: directory).appending(path: "signed-by-app.eml"))
        }
    }

    @Test("Signed with S/MIME: the same, with a CMS signature")
    func signsSMIME() throws {
        let own = try identity()
        let raw = try OutgoingMail.sign(letter(), as: own)
        let entity = MIMEEntity(raw)
        #expect(entity.header("Subject") == "Pläne")
        let boundary = try #require(entity.parameters["boundary"])
        let signed = try #require(MIMEEntity.firstPart(of: raw, boundary: boundary))
        let part = try #require(entity.parts.last)
        let signature = try CMSSignature.check([UInt8](part.body), over: [UInt8](signed))
        #expect(signature.isIntact)
        #expect(signature.certificate == own.certificate)
    }

    @Test("With the subject not protected, it goes outside and is not repeated within")
    func openSubject() throws {
        let (key, publicKey) = try addressKey()
        var content = letter()
        content.protectsSubject = false
        let raw = try OutgoingMail.seal(content, to: [publicKey], signer: key)
        #expect(MIMEEntity(raw).header("Subject") == "Pläne")
        let opened = try EncryptedMail.open(raw, keys: [key], signers: [publicKey])
        #expect(opened.subject == nil)
        #expect(opened.text == "Hello\r\n")
    }

    @Test("Text inside its signature comes out without a key, and a change shows")
    func opaque() throws {
        func mail(_ der: Data) -> Data {
            Data(
                """
                Subject: Signed
                Content-Type: application/pkcs7-mime; smime-type=signed-data; name="smime.p7m"
                Content-Transfer-Encoding: base64

                \(der.base64EncodedString(options: .lineLength76Characters))
                """.utf8)
        }
        let der = try smimeFixture("opaque.der")
        let opened = try EncryptedMail.openSigned(mail(der))
        #expect(opened.text?.contains("The plan is in the cellar.") == true)
        #expect(opened.signature != .invalid)

        var changed = der
        let word = try #require(changed.range(of: Data("cellar".utf8)))
        changed.replaceSubrange(word, with: Data("garden".utf8))
        #expect(try EncryptedMail.openSigned(mail(changed)).signature == .invalid)

        #expect(throws: EncryptedMail.Failure.notEncrypted) {
            try EncryptedMail.openSigned(Data("Subject: hi\r\n\r\nHello\r\n".utf8))
        }
    }

    @Test("What is handed to a server that keeps mail readable is the whole inner message")
    func inner() throws {
        let (key, publicKey) = try addressKey()
        var content = letter()
        content.files = [.init(name: "a.txt", type: "text/plain", data: Data("abc".utf8))]
        let raw = try OutgoingMail.seal(content, to: [publicKey], signer: key)
        let inner = MIMEEntity(try EncryptedMail.inner(of: raw, keys: [key], identities: []))
        #expect(inner.header("Subject") == "Pläne")
        let read = EncryptedMail.read(inner, signature: .none)
        #expect(read.text == "Hello\r\n")
        #expect(read.attachments.map(\.name) == ["a.txt"])

        // S/MIME signs inside the envelope; the server gets what was signed.
        let own = try identity()
        let sealed = try OutgoingMail.seal(content, to: [own.certificate], signer: own)
        let clear = MIMEEntity(try EncryptedMail.inner(of: sealed, keys: [], identities: [own]))
        #expect(clear.header("Subject") == "Pläne")
    }

    @Test("An inline block is handed over as a message, since it is only text")
    func innerOfInline() throws {
        let (key, publicKey) = try addressKey()
        let block = try OpenPGP.encrypt(Array("Grüße\nan alle".utf8), to: [publicKey])
        let raw = Data("Content-Type: text/plain\r\n\r\n\(block)".utf8)
        let inner = MIMEEntity(try EncryptedMail.inner(of: raw, keys: [key], identities: []))
        #expect(inner.mediaType == "text/plain")
        #expect(inner.text == "Grüße\r\nan alle")
    }
}

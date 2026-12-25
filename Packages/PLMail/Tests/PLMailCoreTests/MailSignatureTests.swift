import Foundation
import JMAPKit
import Testing

@testable import PLMailCore

/// What the server found in a signature, from its answer to the reader (#44).
@Suite("Signed mail")
struct MailSignatureTests {
    @Test("Every word the server has, and one it may learn later")
    func states() {
        #expect(MailSignature(state: "valid", signer: nil).state == .valid)
        #expect(MailSignature(state: "unknown_key", signer: nil).state == .unknownKey)
        #expect(MailSignature(state: "key_changed", signer: nil).state == .keyChanged)
        #expect(MailSignature(state: nil, signer: nil).state == .pending)
        #expect(MailSignature(state: "revoked", signer: "ab").state == .pending)
    }

    @Test("A fingerprint is grouped for comparing, an address is left alone")
    func signer() {
        #expect(MailSignature(state: "valid", signer: "0123abcdef").signer == "0123 ABCD EF")
        #expect(MailSignature(state: "valid", signer: "a@b.test").signer == "a@b.test")
        #expect(MailSignature(state: nil, signer: "0123").signer == nil)
    }

    private func email(_ change: (inout Email) -> Void) -> Email {
        var email = Email(id: EmailID("e1"))
        email.threadID = ThreadID("t1")
        email.mailboxIDs = JMAPIDSet([MailboxID("70")])
        change(&email)
        return email
    }

    private func stored(_ emails: [Email]) async throws -> MessageSnapshot {
        let store = SyncStore(modelContainer: MailStack.makeContainer(inMemory: true))
        for email in emails {
            try await store.upsert(
                emails: [email],
                threads: [MailThread(id: ThreadID("t1"), emailIDs: [EmailID("e1")])],
                accountKey: "srv/1", emailState: nil)
        }
        return try #require(
            try await store.messages(threadID: "t1", accountKey: "srv/1").first)
    }

    @Test("A fetch that did not ask leaves the answer; one that did replaces it")
    func narrowFetch() async throws {
        let checked = email {
            $0.cryptoType = "pgp_signed"
            $0.signatureState = "valid"
            $0.signer = "0123abcd"
            $0.decryptedOnServer = false
        }
        let kept = try await stored([checked, email { $0.subject = "Hello" }])
        #expect(kept.signature == MailSignature(state: "valid", signer: "0123abcd"))

        let again = email {
            $0.cryptoType = "pgp_signed"
            $0.decryptedOnServer = false
        }
        #expect(try await stored([checked, again]).signature?.state == .pending)
    }

    @Test("Encrypted mail the server keeps readable is not opened here")
    func keptReadable() async throws {
        let message = try await stored([
            email {
                $0.cryptoType = "pgp_encrypted"
                $0.decryptedOnServer = true
            }
        ])
        #expect(message.isKeptReadable)
        #expect(message.isEncrypted == false)
        #expect(message.needsOpening == false)
        #expect(message.signature == nil)
    }
}

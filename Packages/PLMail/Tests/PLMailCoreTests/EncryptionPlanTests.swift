import JMAPKit
import Testing

@testable import PLMailCore

/// The composer's lock decides as the web's encryption controller does
/// (#7, pl_mail#703).
@Suite("Encryption plan")
struct EncryptionPlanTests {
    private let key = ContactKeyLookup.Recipient.Key(fingerprint: "AA", publicKey: "")

    private func infos(_ list: [(String, Bool, String)]) -> [String: ContactKeyLookup.Recipient] {
        Dictionary(
            uniqueKeysWithValues: list.map {
                ($0.0, .init(email: $0.0, key: $0.1 ? key : nil, encrypt: $0.2))
            })
    }

    @Test("Automatic: encrypted when everyone has a key")
    func everyoneHasAKey() {
        let plan = EncryptionPlan.decide(
            mode: .auto, emails: ["a@x", "b@x"],
            infos: infos([("a@x", true, "auto"), ("b@x", true, "auto")]),
            offered: true)
        #expect(plan.encrypt)
        #expect(plan.blocked == nil)
    }

    @Test("Automatic: a Never rule keeps it plain")
    func never() {
        let plan = EncryptionPlan.decide(
            mode: .auto, emails: ["a@x"], infos: infos([("a@x", true, "never")]), offered: true)
        #expect(plan.encrypt == false)
    }

    @Test("Automatic: someone without a key makes it plain, and says who")
    func partial() {
        let plan = EncryptionPlan.decide(
            mode: .auto, emails: ["a@x", "b@x"],
            infos: infos([("a@x", true, "auto"), ("b@x", false, "auto")]),
            offered: true)
        #expect(plan.encrypt == false)
        #expect(plan.partial == ["b@x"])
        #expect(plan.blocked == nil)
    }

    @Test("Automatic: an Always rule refuses to send it plain")
    func always() {
        let plan = EncryptionPlan.decide(
            mode: .auto, emails: ["a@x", "b@x"],
            infos: infos([("a@x", true, "always"), ("b@x", false, "auto")]),
            offered: true)
        #expect(plan.blocked == .partial(["b@x"]))
    }

    @Test("Switched on: blocked by the recipients without a key")
    func onMissing() {
        let plan = EncryptionPlan.decide(
            mode: .on, emails: ["a@x", "b@x"], infos: infos([("a@x", true, "auto")]), offered: true)
        #expect(plan.encrypt)
        #expect(plan.blocked == .missing(["b@x"]))
    }

    @Test("Switched off, or not offered: plain")
    func off() {
        let known = infos([("a@x", true, "always")])
        #expect(
            EncryptionPlan.decide(mode: .off, emails: ["a@x"], infos: known, offered: true).encrypt
                == false)
        #expect(
            EncryptionPlan.decide(mode: .auto, emails: ["a@x"], infos: known, offered: false)
                .encrypt == false)
    }

    // MARK: - S/MIME

    private let certificate = ContactKeyLookup.Recipient.Certificate(
        fingerprint: "CC", certificate: "")

    private func sender(key: Bool = true, certificate: Bool = true) -> ContactKeyLookup.Sender {
        .init(email: "me@x", fingerprint: key ? "AA" : nil, smime: certificate ? "CC" : nil)
    }

    /// `a@x` has both, `b@x` a certificate only.
    private var mixed: [String: ContactKeyLookup.Recipient] {
        [
            "a@x": .init(email: "a@x", key: key, smime: certificate),
            "b@x": .init(email: "b@x", smime: certificate),
        ]
    }

    @Test("OpenPGP when everyone has a key, else S/MIME when everyone has a certificate")
    func scheme() {
        let one = EncryptionPlan.decide(
            mode: .auto, emails: ["a@x"], infos: mixed, sender: sender(), offered: true)
        #expect(one.encrypt && one.scheme == .openPGP)
        let two = EncryptionPlan.decide(
            mode: .auto, emails: ["a@x", "b@x"], infos: mixed, sender: sender(), offered: true)
        #expect(two.encrypt && two.scheme == .smime)
        let ownCertificateOnly = EncryptionPlan.decide(
            mode: .auto, emails: ["a@x"], infos: mixed, sender: sender(key: false), offered: true)
        #expect(ownCertificateOnly.encrypt && ownCertificateOnly.scheme == .smime)
    }

    @Test("No S/MIME with a Bcc, or without a certificate of one's own")
    func noSMIME() {
        let bcc = EncryptionPlan.decide(
            mode: .auto, emails: ["a@x", "b@x"], infos: mixed, sender: sender(), hasBcc: true,
            offered: true)
        #expect(bcc.encrypt == false)
        #expect(bcc.partial == ["b@x"])
        let without = EncryptionPlan.decide(
            mode: .on, emails: ["a@x", "b@x"], infos: mixed, sender: sender(certificate: false),
            offered: true)
        #expect(without.blocked == .missing(["b@x"]))
    }

    @Test("A From address with nothing to sign with is what blocks, not the recipients")
    func noOwnKey() {
        let plan = EncryptionPlan.decide(
            mode: .on, emails: ["a@x"], infos: mixed,
            sender: sender(key: false, certificate: false), offered: true)
        #expect(plan.blocked == .noOwnKey)
    }
}

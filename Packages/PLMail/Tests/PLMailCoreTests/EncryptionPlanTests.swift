import Foundation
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

    @Test("The person's own setting stops partly encrypted mail, whatever the recipients' rules")
    func blocksPartial() {
        var rules = EncryptionRules()
        rules.blocksPartialEncryption = true
        let known = infos([("a@x", true, "auto"), ("b@x", false, "auto")])
        let plan = EncryptionPlan.decide(
            mode: .auto, emails: ["a@x", "b@x"], infos: known, offered: true, rules: rules)
        #expect(plan.blocked == .partial(["b@x"]))
        // Said for this one message, off is off.
        let off = EncryptionPlan.decide(
            mode: .off, emails: ["a@x", "b@x"], infos: known, offered: true, rules: rules)
        #expect(off.blocked == nil)
    }

    // MARK: - Signed only

    private func signed(
        _ known: [String: ContactKeyLookup.Recipient], _ signing: EncryptionMode = .auto,
        signers: OwnSigners = OwnSigners(hasKey: true), always: Bool = false
    ) -> EncryptionPlan {
        var rules = EncryptionRules()
        rules.signsPlainMail = always
        return EncryptionPlan.decide(
            mode: .off, emails: known.keys.sorted(), infos: known, sender: sender(),
            offered: true, signing: signing, signers: signers, rules: rules)
    }

    @Test("Automatic: signed for whoever can check it, and for everybody when set so")
    func signsAutomatically() {
        let stranger = ["c@x": ContactKeyLookup.Recipient(email: "c@x")]
        #expect(signed(["a@x": .init(email: "a@x", key: key)]).sign)
        #expect(signed(stranger).sign == false)
        #expect(signed(stranger, always: true).sign)
        #expect(signed(["c@x": .init(email: "c@x", sign: "always")]).sign)
        #expect(signed(stranger, .on).sign)
        #expect(signed(["a@x": .init(email: "a@x", key: key)], .off, always: true).sign == false)
    }

    @Test("Nothing to sign with, nothing signed")
    func cannotSign() {
        let plan = signed(["a@x": .init(email: "a@x", key: key)], .on, signers: OwnSigners())
        #expect(plan.sign == false)
        #expect(plan.blocked == nil)
    }

    @Test("Signed with S/MIME unless somebody else on the message uses OpenPGP")
    func signScheme() {
        let both = OwnSigners(hasKey: true, hasCertificate: true)
        #expect(
            signed(["b@x": .init(email: "b@x", smime: certificate)], signers: both).scheme == .smime
        )
        #expect(signed(mixed, signers: both).scheme == .openPGP)
        #expect(
            signed(["me@x": .init(email: "me@x", own: true, key: key)], signers: both).scheme
                == .smime)
        #expect(signed(mixed, signers: OwnSigners(hasCertificate: true)).scheme == .smime)
    }

    @Test("From a mailbox whose key was not handed over: blocked, but plain mail goes")
    func waitingForTheMailboxesKey() {
        let waiting = OwnSigners(isWaitingForKey: true)
        func plan(_ mode: EncryptionMode) -> EncryptionPlan {
            EncryptionPlan.decide(
                mode: mode, emails: ["a@x"], infos: infos([("a@x", true, "auto")]),
                sender: .init(email: "desk@x", fingerprint: "DD", mailbox: 5), offered: true,
                signers: waiting)
        }
        #expect(plan(.auto).blocked == .noMailboxKey)
        #expect(plan(.on).blocked == .noMailboxKey)
        #expect(plan(.off).blocked == nil)
        #expect(plan(.off).sign == false)
    }

    @Test("Encrypted mail is signed in any case")
    func encryptedIsSigned() {
        let plan = EncryptionPlan.decide(
            mode: .on, emails: ["a@x"], infos: mixed, sender: sender(), offered: true,
            signing: .off)
        #expect(plan.encrypt && plan.sign)
    }

    @Test("The rules survive a restart, and are the server's defaults before the first answer")
    func rulesAreKept() throws {
        let name = "EncryptionRules-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(EncryptionRules(defaults: defaults) == EncryptionRules())
        var rules = EncryptionRules()
        rules.protectsSubject = false
        rules.blocksPartialEncryption = true
        rules.keep(in: defaults)
        #expect(EncryptionRules(defaults: defaults) == rules)
    }
}

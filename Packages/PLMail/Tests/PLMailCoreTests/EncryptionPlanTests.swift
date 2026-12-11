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
}

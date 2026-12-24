import Foundation
import JMAPKit
import JMAPTestSupport
import Testing

@testable import PLMailCore

@Suite("Signing in through the browser")
struct BrowserSignInTests {
    private func address(_ text: String = "https://nas.local") throws -> ServerAddress {
        try ServerAddress.parse(text)
    }

    /// The pair RFC 7636 prints in its appendix B.
    @Test("the challenge is the verifier's SHA-256")
    func challenge() {
        #expect(
            BrowserSignIn.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
                == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    @Test("the page is asked for with the device's name and a challenge the server accepts")
    func page() throws {
        let signIn = BrowserSignIn(address: try address(), deviceName: "Ellen's Gerät + 1")
        let url = signIn.url.absoluteString

        #expect(url.hasPrefix("https://nas.local/device/connect?name="))
        #expect(url.contains("name=Ellen%27s%20Ger%C3%A4t%20%2B%201&challenge="))
        #expect(try #require(url.split(separator: "=").last).count == 43)
        #expect(signIn.verifier.count == 43)
        #expect(url.contains(signIn.verifier) == false)
    }

    @Test("no two sign-ins share a verifier")
    func verifierIsFresh() throws {
        let address = try address()

        #expect(
            BrowserSignIn(address: address, deviceName: "a").verifier
                != BrowserSignIn(address: address, deviceName: "a").verifier)
    }

    @Test(
        "only a server that knows no such page is one without it",
        arguments: [(200, true), (302, true), (400, true), (404, false)])
    func offered(status: Int, isOffered: Bool) async throws {
        let transport = MockTransport(body: Data(), statusCode: status)

        #expect(
            try await BrowserSignIn.isOffered(by: try address(), transport: transport)
                == isOffered)
    }

    @Test("an unknown certificate is asked about before the browser opens")
    func certificate() async throws {
        let transport = MockTransport { _ in
            throw JMAPError.untrustedCertificate(host: "nas.local", fingerprint: "ab")
        }

        await #expect {
            try await BrowserSignIn.isOffered(by: try address(), transport: transport)
        } throws: { error in
            guard case DevicePairing.Failure.untrustedCertificate = error else { return false }
            return true
        }
    }

    // MARK: - The answer

    private let transferKey = [UInt8](0..<32)

    private func redeem(
        fragment: String, keys: String?, verifier: String? = nil
    ) async throws -> (DevicePairing.Paired, MockTransport) {
        var answer = ["secret": "plmail_x", "username": "ellen@example.org"]
        answer["keys"] = keys
        let transport = MockTransport(body: try JSONEncoder().encode(answer))
        var request = try DevicePairing.parse(
            "plmail://pair?host=https%3A%2F%2Fnas.local&code=abc" + fragment)
        request.verifier = verifier
        let paired = try await DevicePairing().redeem(
            request, deviceName: "Phone", transport: transport)
        return (paired, transport)
    }

    private func sealed(_ json: String) throws -> String {
        try KeyWrapping.seal(
            [UInt8](json.utf8), with: transferKey, purpose: "plmail/pairing-transfer")
    }

    @Test("the verifier goes along with a browser's code, and with no other")
    func sendsVerifier() async throws {
        let (_, browser) = try await redeem(fragment: "", keys: nil, verifier: "secret-verifier")
        let (_, scanned) = try await redeem(fragment: "", keys: nil)
        let sent = try browser.recorded.map { try bodyKeys($0.body) }
        let plain = try scanned.recorded.map { try bodyKeys($0.body) }

        #expect(sent.first?["verifier"] == "secret-verifier")
        #expect(plain.first?.keys.contains("verifier") == false)
    }

    private func bodyKeys(_ body: Data?) throws -> [String: String] {
        try JSONDecoder().decode([String: String].self, from: #require(body))
    }

    @Test("the keys the browser sealed open with the link's fragment")
    func opensKeys() async throws {
        let key = Data(repeating: 7, count: 32)
        let bundle = try sealed(
            #"{"v":1,"userKeys":[{"id":3,"key":"\#(key.base64EncodedString())"}]}"#)
        let (paired, _) = try await redeem(
            fragment: "#k=" + Data(transferKey).base64URL, keys: bundle)

        #expect(paired.userKeys == [3: [UInt8](key)])
    }

    @Test(
        "keys that do not open never cost the mailbox",
        arguments: ["", "#k=", "#k=short", "#k=" + String(repeating: "A", count: 43)])
    func unopenedKeys(fragment: String) async throws {
        let (paired, _) = try await redeem(
            fragment: fragment, keys: try sealed(#"{"v":1,"userKeys":[]}"#))

        #expect(paired.userKeys.isEmpty)
        #expect(paired.username == "ellen@example.org")
    }
}

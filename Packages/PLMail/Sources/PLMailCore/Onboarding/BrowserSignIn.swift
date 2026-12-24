import CryptoKit
import Foundation
import JMAPKit

/// Signing in through the browser (pl_mail#950).
///
/// The server's page is behind its ordinary login, so a password, a second
/// factor and single sign-on all work there. Once the person confirms, the
/// page opens the same `plmail://pair` link a pairing code carries.
///
/// Any app can register the `plmail` scheme, so a code handed back through it
/// could be caught on its way. The server ties it to a challenge and refuses
/// it without the ``verifier`` behind that, which never leaves this app:
/// OAuth's PKCE (RFC 7636, S256), for the same reason.
public struct BrowserSignIn: Hashable, Sendable {
    public let url: URL
    let verifier: String

    /// - Parameters:
    ///   - address: The server to sign in to.
    ///   - deviceName: What the server's page, and later the app-password
    ///     list, call this device.
    ///   - secret: The verifier's bytes; made up here unless a test says
    ///     otherwise.
    public init(address: ServerAddress, deviceName: String, secret: [UInt8]? = nil) {
        var generator = SystemRandomNumberGenerator()
        let bytes =
            secret ?? (0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        verifier = Data(bytes).base64URL
        // Only what needs no escaping anywhere: a "+" left as it is would
        // reach the server as a space.
        let name = deviceName.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        url = Self.page(of: address)
            .withEncodedQuery("name=\(name)&challenge=\(Self.challenge(for: verifier))")
    }

    static func challenge(for verifier: String) -> String {
        Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
    }

    /// Whether the server has the page: older ones answer that they know no
    /// such address, which the browser would show as a bare error page.
    /// - Throws: ``DevicePairing/Failure``, an unknown certificate among them,
    ///   so it is asked about before the browser opens.
    public static func isOffered(
        by address: ServerAddress, transport: any JMAPTransport
    ) async throws(DevicePairing.Failure) -> Bool {
        do {
            let (_, response) = try await transport.send(URLRequest(url: page(of: address)))
            return response.statusCode != 404
        } catch JMAPError.untrustedCertificate(let host, let fingerprint) {
            throw .untrustedCertificate(host: host, fingerprint: fingerprint)
        } catch {
            throw .unreachable(address.host)
        }
    }

    private static func page(of address: ServerAddress) -> URL {
        address.baseURL.appending(path: "device/connect")
    }
}

extension URL {
    fileprivate func withEncodedQuery(_ query: String) -> URL {
        var components = URLComponents(url: self, resolvingAgainstBaseURL: false)
        components?.percentEncodedQuery = query
        return components?.url ?? self
    }
}

extension Data {
    /// base64url without padding, as PKCE and the pairing link write it.
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    init?(base64URL text: String) {
        let plain = text.replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        self.init(
            base64Encoded: plain + String(repeating: "=", count: (4 - plain.count % 4) % 4))
    }
}

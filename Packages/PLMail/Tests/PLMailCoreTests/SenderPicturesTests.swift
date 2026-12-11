import Foundation
import JMAPKit
import JMAPTestSupport
import Testing

@testable import PLMailCore

@Suite("Sender pictures")
struct SenderPicturesTests {
    private func client(_ transport: MockTransport) throws -> JMAPClient {
        JMAPClient(
            discoveryURL: try #require(URL(string: "https://nas.local/.well-known/jmap")),
            credential: .appPassword("plmail_" + String(repeating: "a", count: 64)),
            transport: transport
        )
    }

    @Test("a picture is fetched from the server's origin with credentials, once")
    func fetchedOnce() async throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        let transport = MockTransport(body: png)
        let pictures = SenderPictures(client: try client(transport))
        let path = "/jmap/sender-picture/u3-\(UUID().uuidString.prefix(8))"

        #expect(await pictures.data(for: path) == png)
        #expect(await pictures.data(for: path) == png)

        #expect(transport.requestCount == 1)
        let request = try #require(transport.recorded.first)
        #expect(request.url.absoluteString == "https://nas.local" + path)
        #expect(request.authorization?.hasPrefix("Bearer ") == true)
    }

    @Test("a picture that is gone is not asked for again this run")
    func goneOnce() async throws {
        let transport = MockTransport(body: Data(), statusCode: 404)
        let pictures = SenderPictures(client: try client(transport))
        let path = "/jmap/sender-picture/s1-\(UUID().uuidString.prefix(8))"

        #expect(await pictures.data(for: path) == nil)
        #expect(await pictures.data(for: path) == nil)
        #expect(transport.requestCount == 1)
    }
}

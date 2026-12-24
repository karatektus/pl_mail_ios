import Foundation
import XCTest

/// The test server, called directly: what a UI test puts in place before it
/// runs and back afterwards, so no test depends on what another left behind.
struct TestServer {
    let server: String
    let token: String

    init() throws {
        let environment = ProcessInfo.processInfo.environment
        server = try XCTUnwrap(environment["PLMAIL_TEST_SERVER"])
        token = try XCTUnwrap(environment["PLMAIL_TEST_TOKEN"])
    }

    /// One method call; its arguments back.
    @discardableResult
    func call(
        _ method: String, _ arguments: [String: Any], using: [String]
    ) throws
        -> [String: Any]
    {
        var request = URLRequest(url: try XCTUnwrap(URL(string: "\(server)/jmap/api")))
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "using": ["urn:ietf:params:jmap:core"] + using,
            "methodCalls": [[method, arguments, "c"]],
        ])
        let json = try JSONSerialization.jsonObject(with: try fetch(request)) as? [String: Any]
        let responses = try XCTUnwrap(json?["methodResponses"] as? [[Any]])
        return try XCTUnwrap(responses.first?[1] as? [String: Any])
    }

    /// The Session object: which accounts there are and what they can do.
    func session() throws -> [String: Any] {
        var request = URLRequest(url: try XCTUnwrap(URL(string: "\(server)/jmap/session")))
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return try XCTUnwrap(
            JSONSerialization.jsonObject(with: try fetch(request)) as? [String: Any])
    }

    /// Puts a raw message into a mailbox of account 1, and gives its id.
    @discardableResult
    func deliver(_ raw: String, to mailbox: String = "1") throws -> String {
        var request = URLRequest(url: try XCTUnwrap(URL(string: "\(server)/jmap/upload/1")))
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("message/rfc822", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(raw.replacingOccurrences(of: "\n", with: "\r\n").utf8)
        let blob = try JSONSerialization.jsonObject(with: try fetch(request)) as? [String: Any]
        let email: [String: Any] = [
            "blobId": try XCTUnwrap(blob?["blobId"]), "mailboxIds": [mailbox: true],
        ]
        let imported = try call(
            "Email/import", ["accountId": "1", "emails": ["m": email]],
            using: ["urn:ietf:params:jmap:mail"])
        let created = (imported["created"] as? [String: [String: Any]])?["m"]

        return try XCTUnwrap(created?["id"] as? String, "Not imported: \(imported)")
    }

    /// Sets server-kept preferences (pl_mail#1119).
    func preferences(_ patch: [String: Any]) throws {
        try call(
            "Preferences/set", ["update": ["singleton": patch]],
            using: ["urn:plmail:params:jmap:preferences"])
    }

    private func fetch(_ request: URLRequest) throws -> Data {
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var body: Data?
        URLSession.shared.dataTask(with: request) { data, _, _ in
            body = data
            done.signal()
        }.resume()
        done.wait()
        return try XCTUnwrap(body)
    }
}

import Foundation
import XCTest

/// The test server, called directly: what a UI test puts in place before it
/// runs and back afterwards, so no test depends on what another left behind.
struct TestServer {
    let server: String
    let token: String

    /// With somebody else's token, to act as them.
    init(token other: String? = nil) throws {
        let environment = ProcessInfo.processInfo.environment
        server = try XCTUnwrap(environment["PLMAIL_TEST_SERVER"])
        token = try XCTUnwrap(other ?? environment["PLMAIL_TEST_TOKEN"])
    }

    /// One method call; its arguments back.
    @discardableResult
    func call(
        _ method: String, _ arguments: [String: Any], using: [String]
    ) throws
        -> [String: Any]
    {
        try XCTUnwrap(try calls([(method, arguments)], using: using).first)
    }

    /// Several method calls in one request; the arguments of each answer.
    @discardableResult
    func calls(
        _ calls: [(method: String, arguments: [String: Any])], using: [String]
    ) throws -> [[String: Any]] {
        var request = URLRequest(url: try XCTUnwrap(URL(string: "\(server)/jmap/api")))
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "using": ["urn:ietf:params:jmap:core"] + using,
            "methodCalls": calls.enumerated().map {
                [$0.element.method, $0.element.arguments, "c\($0.offset)"] as [Any]
            },
        ])
        let json = try JSONSerialization.jsonObject(with: try fetch(request)) as? [String: Any]
        let responses = try XCTUnwrap(json?["methodResponses"] as? [[Any]])
        return try responses.map { try XCTUnwrap($0[1] as? [String: Any]) }
    }

    /// The Session object: which accounts there are and what they can do.
    func session() throws -> [String: Any] {
        var request = URLRequest(url: try XCTUnwrap(URL(string: "\(server)/jmap/session")))
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return try XCTUnwrap(
            JSONSerialization.jsonObject(with: try fetch(request)) as? [String: Any])
    }

    /// Puts a raw message into a mailbox, account 1's by default. Gives its id.
    @discardableResult
    func deliver(
        _ raw: String, to mailbox: String = "1", of account: String = "1"
    ) throws -> String {
        var request = URLRequest(
            url: try XCTUnwrap(URL(string: "\(server)/jmap/upload/\(account)")))
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("message/rfc822", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(raw.replacingOccurrences(of: "\n", with: "\r\n").utf8)
        let blob = try JSONSerialization.jsonObject(with: try fetch(request)) as? [String: Any]
        let email: [String: Any] = [
            "blobId": try XCTUnwrap(blob?["blobId"]), "mailboxIds": [mailbox: true],
        ]
        let imported = try call(
            "Email/import", ["accountId": account, "emails": ["m": email]],
            using: ["urn:ietf:params:jmap:mail"])
        let created = (imported["created"] as? [String: [String: Any]])?["m"]

        return try XCTUnwrap(created?["id"] as? String, "Not imported: \(imported)")
    }

    /// A conversation of its own at the top of the inbox, the newest message
    /// just now.
    func deliverConversation(
        _ subject: String, messages count: Int, from sender: String = "Ada <ada@example.org>"
    ) throws {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        var earlier: [String] = []

        for number in 1...count {
            let id = "<\(UUID().uuidString)@example.org>"
            let date = Date.now.addingTimeInterval(TimeInterval(-60 * (count - number)))
            var head = [
                "From: \(sender)", "To: mailbox@e2e.test",
                "Subject: \(number == 1 ? "" : "Re: ")\(subject)",
                "Message-ID: \(id)", "Date: \(format.string(from: date))",
                "Content-Type: text/plain; charset=utf-8",
            ]
            if let last = earlier.last {
                head += ["In-Reply-To: \(last)", "References: \(earlier.joined(separator: " "))"]
            }
            try deliver((head + ["", "Message \(number) of \(count)."]).joined(separator: "\n"))
            earlier.append(id)
        }
    }

    /// The user's own objects of a kind that are called `title` are removed,
    /// and `object` put in their place. Gives its id.
    @discardableResult
    func replace(
        _ kind: String, titled name: ([String: Any]) -> String?, _ title: String,
        using capability: String, with object: [String: Any]? = nil
    ) throws -> String? {
        let ids = try call("\(kind)/query", ["accountId": "local"], using: [capability])["ids"]
        let found = try call(
            "\(kind)/get", ["accountId": "local", "ids": ids ?? [String]()], using: [capability])
        let old = (found["list"] as? [[String: Any]] ?? [])
            .filter { name($0) == title }.compactMap { $0["id"] as? String }
        var changes: [String: Any] = ["accountId": "local"]
        if old.isEmpty == false { changes["destroy"] = old }
        if let object { changes["create"] = ["new": object] }
        guard changes.count > 1 else { return nil }

        let answer = try call("\(kind)/set", changes, using: [capability])
        guard object != nil else { return nil }
        let created = (answer["created"] as? [String: [String: Any]])?["new"]
        return try XCTUnwrap(created?["id"] as? String, "Not created: \(answer)")
    }

    static var today: String {
        let day = Calendar.current.dateComponents([.year, .month, .day], from: .now)
        return String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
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

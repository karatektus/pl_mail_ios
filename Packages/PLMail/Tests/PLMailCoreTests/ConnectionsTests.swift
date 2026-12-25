import Foundation
import JMAPKit
import JMAPTestSupport
import Testing

@testable import PLMailCore

/// Connected services (#38): browsed folder by folder, files taken one at a
/// time, and an attachment saved where it was told to go.
@MainActor
@Suite("Connected services")
struct ConnectionsTests {
    /// Answers each call from the closure it was given, and keeps the calls.
    private final class Server: @unchecked Sendable {
        private let lock = NSLock()
        private var asked: [(name: String, arguments: [String: Any], timeout: TimeInterval)] = []
        private let answer: @Sendable (String, [String: Any]) -> String

        init(_ answer: @escaping @Sendable (String, [String: Any]) -> String) {
            self.answer = answer
        }

        func calls(_ name: String) -> [[String: Any]] {
            lock.withLock { asked.filter { $0.name == name }.map(\.arguments) }
        }

        var timeouts: [TimeInterval] { lock.withLock { asked.map(\.timeout) } }

        var client: JMAPClient {
            JMAPClient(
                discoveryURL: URL(string: "https://fake.test/.well-known/jmap")!,
                credential: .appPassword("plmail_" + String(repeating: "a", count: 64)),
                transport: MockTransport { [self] request in
                    let isSession = request.url?.path.hasSuffix("/.well-known/jmap") == true
                    return (
                        isSession ? Self.session : try reply(to: request),
                        MockTransport.response(for: request)
                    )
                })
        }

        private func reply(to request: URLRequest) throws -> Data {
            let json =
                try JSONSerialization.jsonObject(with: request.httpBody ?? Data())
                as? [String: Any]
            let responses = (json?["methodCalls"] as? [[Any]] ?? []).map { call -> String in
                let name = call[0] as? String ?? ""
                let arguments = call[1] as? [String: Any] ?? [:]
                lock.withLock { asked.append((name, arguments, request.timeoutInterval)) }
                let body = answer(name, arguments)
                let given = body.hasPrefix("{\"type\"") ? "error" : name
                return "[\"\(given)\", \(body), \"\(call[2])\"]"
            }
            return Data(
                """
                {"methodResponses": [\(responses.joined(separator: ","))], "sessionState": "1"}
                """.utf8)
        }

        static let session = Data(
            """
            {"capabilities": {"urn:ietf:params:jmap:core": {
                "maxSizeUpload": 1, "maxConcurrentUpload": 1, "maxSizeRequestObject": 1000000,
                "maxConcurrentRequests": 4, "maxCallsInRequest": 32, "maxObjectsInGet": 500,
                "maxObjectsInSet": 500, "collationAlgorithms": []},
              "urn:plmail:params:jmap:integrations": {
                "thumbnailUrl": "https://fake.test/i/{integrationId}/t?file={fileId}"}},
             "accounts": {"1": {"name": "Me", "isPersonal": true, "isReadOnly": false,
                "accountCapabilities": {}}},
             "primaryAccounts": {}, "username": "me", "apiUrl": "https://fake.test/api",
             "downloadUrl": "https://fake.test/d", "uploadUrl": "https://fake.test/u",
             "eventSourceUrl": "https://fake.test/e", "state": "1"}
            """.utf8)
    }

    private let cloud = IntegrationInfo(id: "1", name: "Cloud", lastDestination: "Scans/2026")
    private let photos = IntegrationInfo(
        id: "2", name: "Photos", destinationKind: .album, acceptedTypes: ["image/*", "video/*"],
        isMediaLibrary: true)

    private nonisolated static func folder(_ id: String, _ name: String? = nil) -> String {
        #"{"id": "\#(id)", "name": "\#(name ?? id)", "kind": "folder", "isFolder": true}"#
    }

    private nonisolated static func file(
        _ id: String, at date: String = "2026-12-01T10:00:00+00:00"
    )
        -> String
    {
        #"{"id": "\#(id)", "name": "\#(id)", "kind": "file", "isFolder": false, "size": 5, "#
            + #""type": "image/png", "modifiedAt": "\#(date)"}"#
    }

    private nonisolated static func page(
        _ entries: [String], breadcrumb: [String] = [], shortcuts: [String] = [],
        next: String? = nil, buckets: String = "[]"
    ) -> String {
        """
        {"entries": [\(entries.joined(separator: ","))], "canSearch": true,
         "breadcrumb": [\(breadcrumb.joined(separator: ","))],
         "shortcuts": [\(shortcuts.joined(separator: ","))],
         "nextCursor": \(next.map { "\"\($0)\"" } ?? "null"), "buckets": \(buckets)}
        """
    }

    private func browser(
        _ source: IntegrationInfo, _ purpose: ConnectionBrowser.Purpose, _ server: Server
    ) -> ConnectionBrowser {
        ConnectionBrowser(
            source: source, purpose: purpose, connections: Connections(client: server.client))
    }

    @Test("a photo library is offered pictures and no documents")
    func acceptedTypes() {
        #expect(photos.accepts(type: "image/png"))
        #expect(photos.accepts(type: "Video/MP4; codecs=x"))
        #expect(photos.accepts(type: "application/pdf") == false)
        #expect(cloud.accepts(type: "application/pdf"))
    }

    @Test("the list says which connections take files and which give them")
    func lists() async {
        let server = Server { _, _ in
            """
            {"list": [{"id": "1", "name": "Cloud", "canUpload": true, "canAttach": true},
                      {"id": "2", "name": "Photos", "canUpload": true, "canAttach": false,
                       "acceptedTypes": ["image/*"], "destinationKind": "hologram"}]}
            """
        }
        let connections = Connections(client: server.client)
        await connections.refresh()

        #expect(connections.sources.map(\.name) == ["Cloud"])
        #expect(connections.targets(forType: "application/pdf").map(\.name) == ["Cloud"])
        #expect(connections.targets(forType: "image/png").count == 2)

        await connections.refreshIfOld()
        await connections.refreshIfOld()
        #expect(server.calls("Integration/get").count == 2)
    }

    @Test("folders open and close, and ticks survive it")
    func browsing() async {
        let server = Server { _, arguments in
            switch (arguments["folderId"] as? String, arguments["query"] as? String) {
            case (nil, nil): Self.page([Self.folder("Documents"), Self.file("notes")])
            case ("Documents", nil): Self.page([Self.file("Documents/lease")])
            case ("Documents", "le"): Self.page([Self.file("found")])
            default: #"{"type": "serverFail", "description": "Not there."}"#
            }
        }
        let browser = browser(cloud, .attaching, server)
        browser.start()
        await browser.settle()
        #expect(browser.entries.map(\.id) == ["Documents", "notes"])
        #expect(browser.canGoBack == false)
        browser.toggle(browser.entries[1])

        browser.open(browser.entries[0])
        await browser.settle()
        browser.toggle(browser.entries[0])
        #expect(browser.chosen.map(\.id) == ["notes", "Documents/lease"])

        // A search is within the folder, and back leaves only the search.
        browser.query = " le "
        browser.search()
        await browser.settle()
        #expect(browser.entries.map(\.id) == ["found"])
        #expect(browser.searched == "le")
        browser.back()
        await browser.settle()
        #expect(browser.entries.map(\.id) == ["Documents/lease"])
        #expect(browser.query.isEmpty)

        browser.back()
        await browser.settle()
        #expect(browser.path.isEmpty)
        browser.toggle(browser.entries[1])
        #expect(browser.chosen.map(\.id) == ["Documents/lease"])
    }

    @Test("a long folder comes in pages, and an entry on two of them once")
    func paging() async {
        let server = Server { _, arguments in
            arguments["cursor"] as? String == "2"
                ? Self.page([Self.file("b"), Self.file("c")])
                : Self.page([Self.file("a"), Self.file("b")], next: "2")
        }
        let browser = browser(cloud, .attaching, server)
        browser.start()
        await browser.settle()
        #expect(browser.hasMore)
        browser.loadMore()
        browser.loadMore()
        await browser.settle()
        #expect(browser.entries.map(\.id) == ["a", "b", "c"])
        #expect(browser.hasMore == false)
        #expect(server.calls("Integration/browse").count == 2)
    }

    @Test("a service that is down says why in its own words")
    func failure() async {
        let server = Server { _, _ in
            #"{"type": "serverFail", "description": "Nextcloud did not answer."}"#
        }
        let browser = browser(cloud, .attaching, server)
        browser.start()
        await browser.settle()
        #expect(browser.errorMessage == "Nextcloud did not answer.")
        #expect(browser.isLoading == false)
    }

    @Test("a month opens the library's timeline there")
    func months() async throws {
        let bucket =
            #"[{"cursor": "2025-10-31@1", "label": "2025", "count": 3, "month": "2025-10"}]"#
        let server = Server { _, _ in Self.page([Self.file("a")], buckets: bucket) }
        let browser = browser(photos, .attaching, server)
        browser.start()
        await browser.settle()
        browser.openMonth(try #require(browser.months.first))
        await browser.settle()

        let asked = server.calls("Integration/browse").last
        #expect(asked?["folderId"] as? String == "timeline")
        #expect(asked?["cursor"] as? String == "2025-10-31@1")
        #expect(browser.canGoBack)
        browser.back()
        #expect(browser.month == nil)
    }

    @Test("photos stand under their day, and a search has no days")
    func days() async throws {
        let server = Server { _, _ in
            Self.page([
                Self.file("a", at: "2026-12-03T10:00:00+00:00"),
                Self.file("b", at: "2026-12-03T08:00:00Z"),
                Self.file("c", at: "2026-12-01T10:00:00+00:00"), Self.file("d", at: "soon"),
            ])
        }
        let browser = browser(photos, .attaching, server)
        browser.start()
        await browser.settle()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt

        let days = browser.days(in: calendar)
        #expect(days.map { $0.photos.map(\.id) } == [["a", "b"], ["c"], ["d"]])
        #expect(days.last?.day == nil)

        browser.query = "dog"
        browser.search()
        await browser.settle()
        #expect(browser.days(in: calendar).count == 1)
    }

    @Test("a save opens in the folder the last one went to, and lists folders only")
    func lastDestination() async {
        let server = Server { _, _ in
            Self.page(
                [Self.folder("Scans/2026/May"), Self.file("Scans/2026/x")],
                breadcrumb: [
                    Self.folder("", "Nextcloud"), Self.folder("Scans"),
                    Self.folder("Scans/2026", "2026"),
                ])
        }
        let browser = browser(cloud, .saving, server)
        browser.start()
        await browser.settle()
        #expect(browser.path.map(\.name) == ["Scans", "2026"])
        #expect(browser.destination == "Scans/2026")
        #expect(browser.entries.map(\.id) == ["Scans/2026/May"])
    }

    @Test("a folder that is gone opens the top instead")
    func goneDestination() async {
        let server = Server { _, arguments in
            arguments["folderId"] == nil
                ? Self.page([Self.folder("Scans")])
                : #"{"type": "serverFail", "description": "Not there."}"#
        }
        let browser = browser(cloud, .saving, server)
        browser.start()
        await browser.settle()
        #expect(browser.entries.map(\.id) == ["Scans"])
        #expect(browser.destination.isEmpty)
        #expect(browser.errorMessage == nil)
    }

    @Test("a photo library's places to save to are its albums")
    func albums() async {
        let server = Server { _, arguments in
            arguments["folderId"] as? String == "albums"
                ? Self.page([Self.folder("harz", "Harz")])
                : Self.page(
                    [Self.file("photo")],
                    shortcuts: [Self.folder("albums"), Self.folder("people")])
        }
        let browser = browser(photos, .saving, server)
        browser.start()
        await browser.settle()
        #expect(browser.entries.map(\.name) == ["Harz"])
        #expect(browser.isFlat)
    }

    @Test("files are taken one by one, and what did not come is named")
    func fetching() async {
        let server = Server { _, arguments in
            switch (arguments["fileIds"] as? [String])?.first {
            case "a":
                #"{"created": {"a": {"blobId": "u-1", "type": "text/plain", "size": 5, "name": ""}}, "notCreated": []}"#
            case "b":
                #"{"created": [], "notCreated": {"b": {"type": "tooLarge", "description": "157286400"}}}"#
            default:
                #"{"created": [], "notCreated": {"c": {"type": "serverFail", "description": "Gone."}}}"#
            }
        }
        let connections = Connections(client: server.client)
        var progress: [Int] = []
        let fetched = await connections.fetch(
            ["a", "b", "c"].map { IntegrationEntry(id: $0, name: "\($0).txt") },
            from: cloud, into: AccountID("1")
        ) { progress.append($0) }

        #expect(fetched.files.map(\.name) == ["a.txt"])
        #expect(fetched.failures.count == 2)
        #expect(fetched.failures[0].contains("157286400") == false)
        #expect(fetched.failures[1] == "c.txt: Gone.")
        #expect(progress == [1, 2, 3])
        // The server says nothing until the service has answered.
        #expect(server.timeouts.allSatisfy { $0 > 100 })
    }

    @Test("the top level is a choice, and no choice is the default")
    func saving() async {
        let server = Server { _, arguments in
            (arguments["blobIds"] as? [String]) == ["p-1"]
                ? #"{"uploaded": ["p-1"], "notUploaded": []}"#
                : #"{"uploaded": [], "notUploaded": {"p-2": {"type": "serverFail", "description": "Full."}}}"#
        }
        let connections = Connections(client: server.client)
        let account = AccountID("1")
        #expect(
            await connections.save(blobID: "p-1", accountID: account, to: cloud, destination: "")
                == nil)
        #expect(
            await connections.save(blobID: "p-1", accountID: account, to: cloud, destination: nil)
                == nil)
        #expect(
            await connections.save(blobID: "p-2", accountID: account, to: cloud, destination: "x")
                == "Full.")

        let asked = server.calls("Integration/upload")
        #expect(asked[0]["destination"] as? String == "")
        #expect(asked[1]["destination"] == nil)
    }
}

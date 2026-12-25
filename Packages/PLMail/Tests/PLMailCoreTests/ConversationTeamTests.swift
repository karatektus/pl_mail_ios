import Foundation
import JMAPKit
import JMAPTestSupport
import Synchronization
import Testing

@testable import PLMailCore

/// Working together in a shared mailbox (#16): one answer to "what is this
/// person doing here" however many screens are in the conversation, and an
/// assignment that is only believed once the server took it.
@MainActor
@Suite("Conversations of a shared mailbox")
struct ConversationTeamTests {
    /// Just enough server: one shared mailbox, one conversation given to
    /// somebody, and somebody else reading it.
    private final class Server: Sendable {
        struct State {
            var presence: [String] = []
            var assigned: [String] = []
            var assignee: String? = "7"
            var refuses = false
        }

        let state = Mutex(State())

        var client: JMAPClient {
            JMAPClient(
                discoveryURL: URL(string: "https://fake.test/.well-known/jmap")!,
                credential: .appPassword("plmail_" + String(repeating: "a", count: 64)),
                transport: MockTransport { [self] request in
                    let isSession = request.url?.path.hasSuffix("/.well-known/jmap") == true
                    return (
                        isSession ? Self.session : try answer(request.httpBody ?? Data()),
                        MockTransport.response(for: request)
                    )
                })
        }

        private func answer(_ body: Data) throws -> Data {
            let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
            let calls = json?["methodCalls"] as? [[Any]] ?? []
            let responses = calls.map { call -> [Any] in
                let name = call[0] as? String ?? ""
                let arguments = call[1] as? [String: Any] ?? [:]
                return [name, result(name, arguments), call[2]]
            }
            return try JSONSerialization.data(
                withJSONObject: ["methodResponses": responses, "sessionState": "1"])
        }

        private func result(_ name: String, _ arguments: [String: Any]) -> [String: Any] {
            state.withLock { state in
                switch name {
                case "Thread/set":
                    let patch =
                        (arguments["update"] as? [String: [String: Any]])?["t1"] ?? [:]
                    if let said = patch["presence"] {
                        state.presence.append(said as? String ?? "left")
                    }
                    if let person = patch["assigneeId"] {
                        state.assigned.append(person as? String ?? "nobody")
                        if state.refuses {
                            return [
                                "accountId": "1", "newState": "2",
                                "notUpdated": ["t1": ["type": "invalidProperties"]],
                            ]
                        }
                        state.assignee = person as? String
                    }
                    return ["accountId": "1", "newState": "2", "updated": ["t1": NSNull()]]
                case "Thread/get":
                    return [
                        "accountId": "1", "state": "2", "notFound": [String](),
                        "list": [
                            [
                                "id": "t1", "emailIds": ["e1"],
                                "assigneeId": state.assignee ?? NSNull(),
                                "presence": [
                                    ["userId": "7", "name": "Ada", "state": "replying"],
                                    ["userId": "9", "name": "", "state": "reading"],
                                ],
                            ] as [String: Any]
                        ],
                    ]
                default:
                    return [
                        "accountId": "1", "state": "2", "notFound": [String](),
                        "list": [
                            ["id": "e1", "writers": NSNull()],
                            [
                                "id": "e2",
                                "writers": ["startedBy": "7", "sentBy": "8", "onBehalf": true],
                            ],
                        ],
                    ]
                }
            }
        }

        static func session(capabilities: String) -> Data {
            Data(
                """
                {"capabilities": {"urn:ietf:params:jmap:core": {
                    "maxSizeUpload": 1, "maxConcurrentUpload": 1, "maxSizeRequestObject": 1000000,
                    "maxConcurrentRequests": 4, "maxCallsInRequest": 32, "maxObjectsInGet": 500,
                    "maxObjectsInSet": 500, "collationAlgorithms": []}},
                 "accounts": {"1": {"name": "Support", "isPersonal": false, "isReadOnly": false,
                    "accountCapabilities": {"urn:ietf:params:jmap:mail": {}\(capabilities)}}},
                 "primaryAccounts": {"urn:ietf:params:jmap:mail": "1"}, "username": "u",
                 "apiUrl": "https://fake.test/jmap/api",
                 "downloadUrl": "https://fake.test/d/{accountId}/{blobId}/{name}",
                 "uploadUrl": "https://fake.test/u/{accountId}",
                 "eventSourceUrl": "https://fake.test/e", "state": "1"}
                """.utf8)
        }

        static let session = session(
            capabilities: """
                , "urn:plmail:params:jmap:shared-mailbox": {"mail": "read", "send": "on_behalf",
                    "people": [{"id": "7", "name": "Ada", "mayBeAssigned": true},
                               {"id": "8", "name": "Grace"}]}
                """)
    }

    private func store(session: Data = Server.session) async throws -> SyncStore {
        let store = SyncStore(modelContainer: MailStack.makeContainer(inMemory: true))
        try await store.syncAccounts(
            session: try JSONDecoder().decode(Session.self, from: session), serverID: "srv")
        var email = Email(id: EmailID("e1"))
        email.threadID = ThreadID("t1")
        email.receivedAt = UTCDate(Date(timeIntervalSince1970: 1_700_000_000))
        try await store.upsert(
            emails: [email], threads: [MailThread(id: ThreadID("t1"), emailIDs: [EmailID("e1")])],
            accountKey: try #require(try await store.accounts().first).accountKey, emailState: nil)
        return store
    }

    private func key(_ store: SyncStore) async throws -> String {
        try #require(try await store.accounts().first).accountKey
    }

    /// Waits for something another task is about to do.
    private func until(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<500 where condition() == false {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition())
    }

    // MARK: - Presence

    @Test("being there is said, the others are learned, and leaving is said")
    func beats() async throws {
        let server = Server()
        let store = try await store()
        let account = try await key(store)
        let team = ConversationTeam(
            client: server.client, store: store, interval: .milliseconds(20))

        let reading = Task { await team.hold(accountKey: account, threadID: "t1", as: .reading) }
        try await until { server.state.withLock { $0.presence.count } >= 3 }

        // Somebody without a name is nobody a sentence can be about.
        #expect(team.others(accountKey: account, threadID: "t1").map(\.name) == ["Ada"])
        #expect(try await store.assigneeID(threadID: "t1", accountKey: account) == "7")

        reading.cancel()
        try await until { server.state.withLock { $0.presence.last } == "left" }
        #expect(team.others(accountKey: account, threadID: "t1").isEmpty)
        #expect(server.state.withLock { $0.presence.filter { $0 == "left" }.count } == 1)
    }

    /// The composer is a sheet over the reader: both are in the conversation,
    /// and closing the composer is not leaving it.
    @Test("writing a reply beats reading, and goes back to it")
    func replyingWins() async throws {
        let server = Server()
        let store = try await store()
        let account = try await key(store)
        let team = ConversationTeam(client: server.client, store: store, interval: .seconds(60))
        let said = { server.state.withLock { $0.presence } }

        let reading = Task { await team.hold(accountKey: account, threadID: "t1", as: .reading) }
        try await until { said() == ["reading"] }
        let writing = Task { await team.hold(accountKey: account, threadID: "t1", as: .replying) }
        try await until { said() == ["reading", "replying"] }
        writing.cancel()
        try await until { said() == ["reading", "replying", "reading"] }
        reading.cancel()
        try await until { said() == ["reading", "replying", "reading", "left"] }
    }

    @Test("a mailbox nobody else can open says nothing")
    func aloneIsSilent() async throws {
        let server = Server()
        let store = try await store(session: Server.session(capabilities: ""))
        let team = ConversationTeam(client: server.client, store: store)

        await team.hold(accountKey: try await key(store), threadID: "t1", as: .reading)

        #expect(server.state.withLock { $0.presence }.isEmpty)
    }

    // MARK: - Assignment

    @Test("giving it to somebody shows at once and is kept")
    func assigns() async throws {
        let server = Server()
        let store = try await store()
        let account = try await key(store)
        let team = ConversationTeam(client: server.client, store: store)

        #expect(await team.assign("t1", to: "7", accountKey: account))
        #expect(try await store.assigneeID(threadID: "t1", accountKey: account) == "7")
        #expect(await team.assign("t1", to: nil, accountKey: account))
        #expect(try await store.assigneeID(threadID: "t1", accountKey: account) == nil)
        #expect(server.state.withLock { $0.assigned } == ["7", "nobody"])
    }

    @Test("a refused assignment goes back to whom it was")
    func refusalIsUndone() async throws {
        let server = Server()
        let store = try await store()
        let account = try await key(store)
        try await store.setAssignee("7", threadID: "t1", accountKey: account)
        server.state.withLock { $0.refuses = true }
        let team = ConversationTeam(client: server.client, store: store)

        #expect(await team.assign("t1", to: "8", accountKey: account) == false)
        #expect(try await store.assigneeID(threadID: "t1", accountKey: account) == "7")
        #expect(team.assigneeID(accountKey: account, threadID: "t1", stored: "7") == "7")
    }

    @Test("writers come by email, and incoming mail has none")
    func writers() async throws {
        let store = try await store()
        let team = ConversationTeam(client: Server().client, store: store)

        let found = await team.writers(of: ["e1", "e2"], accountKey: try await key(store))

        #expect(found == ["e2": EmailWriters(startedBy: "7", sentBy: "8", onBehalf: true)])
    }

    // MARK: - Whom it can be given to

    private func account(
        send: String = "as",
        people: [Teammate] = [
            Teammate(id: "7", name: "Ada", mayBeAssigned: true), Teammate(id: "8", name: "Grace"),
        ]
    ) -> AccountSnapshot {
        AccountSnapshot(
            accountKey: "a", accountID: AccountID("1"), name: "Support", sharedSendMode: send,
            people: people)
    }

    @Test("only those who can answer are offered, by somebody who can")
    func choices() throws {
        let given = try #require(ConversationAssignment(account: account(), assigneeID: "7"))
        #expect(given.name == "Ada")
        #expect(given.isLost == false)
        #expect(given.choices.map(\.name) == ["Ada"])

        let reader = account(send: "none")
        #expect(ConversationAssignment(account: reader, assigneeID: "7")?.choices == [])
        #expect(ConversationAssignment(account: reader, assigneeID: nil) == nil)
        #expect(ConversationAssignment(account: account(people: []), assigneeID: nil) == nil)
    }

    @Test("one who has left, or can no longer answer, is said to have")
    func lost() {
        #expect(ConversationAssignment(account: account(), assigneeID: "99")?.isLost == true)
        #expect(ConversationAssignment(account: account(), assigneeID: "8")?.isLost == true)
    }

    // MARK: - The wire

    @Test("a patch says only what it is about, and nobody is an explicit null")
    func patches() throws {
        func json(_ patch: ThreadSet.Patch) throws -> String {
            String(decoding: try JSONEncoder().encode(patch), as: UTF8.self)
        }

        #expect(try json(.assigned(to: "7")) == #"{"assigneeId":"7"}"#)
        #expect(try json(.assigned(to: nil)) == #"{"assigneeId":null}"#)
        #expect(try json(.present(.replying)) == #"{"presence":"replying"}"#)
        #expect(try json(.present(nil)) == #"{"presence":null}"#)
        #expect(try json(.shown) == #"{"isNew":false}"#)
    }
}

/// Conversations that change without their mail: `Email/changes` never names
/// them, so an assignment made in the browser needs `Thread/changes`.
@Suite("Following conversations")
struct ThreadDeltaTests {
    /// Answers each method with a canned result, and an unnamed one with an
    /// empty set of changes.
    private func client(_ results: [String: String]) -> (JMAPClient, MockTransport) {
        let transport = MockTransport { request in
            guard request.url?.path.hasSuffix("/.well-known/jmap") == false else {
                return (FakeMailServer.session, MockTransport.response(for: request))
            }
            let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data())
            let calls = (body as? [String: Any])?["methodCalls"] as? [[Any]] ?? []
            let responses = try calls.map { call -> [Any] in
                let name = call[0] as? String ?? ""
                let text =
                    results[name]
                        ?? """
                        {"accountId": "1", "oldState": "5", "newState": "5", "hasMoreChanges": false,
                         "created": [], "updated": [], "destroyed": []}
                        """
                return [name, try JSONSerialization.jsonObject(with: Data(text.utf8)), call[2]]
            }
            return (
                try JSONSerialization.data(
                    withJSONObject: ["methodResponses": responses, "sessionState": "1"]),
                MockTransport.response(for: request)
            )
        }
        return (
            JMAPClient(
                discoveryURL: URL(string: "https://fake.test/.well-known/jmap")!,
                credential: .appPassword("plmail_" + String(repeating: "a", count: 64)),
                transport: transport), transport
        )
    }

    private func store() async throws -> SyncStore {
        let store = SyncStore(modelContainer: MailStack.makeContainer(inMemory: true))
        try await store.syncAccounts(
            session: try JSONDecoder().decode(Session.self, from: FakeMailServer.session),
            serverID: "srv")
        var email = Email(id: EmailID("e1"))
        email.threadID = ThreadID("t1")
        email.receivedAt = UTCDate(Date(timeIntervalSince1970: 1_700_000_000))
        let account = try #require(try await store.accounts().first)
        try await store.upsert(
            emails: [email], threads: [MailThread(id: ThreadID("t1"), emailIDs: [EmailID("e1")])],
            accountKey: account.accountKey, emailState: nil)
        try await store.setEmailState(StateToken(rawValue: "5"), accountKey: account.accountKey)
        return store
    }

    private func posts(_ transport: MockTransport) -> [String] {
        transport.recorded.filter { $0.method == "POST" }
            .map { String(decoding: $0.body ?? Data(), as: UTF8.self) }
    }

    @Test("the first pass only learns where to start, in the same round trip")
    func startsHere() async throws {
        let store = try await store()
        let (client, transport) = client([
            "Thread/get": #"{"accountId": "1", "state": "40", "list": [], "notFound": []}"#
        ])

        await DeltaSync(client: client, store: store).pull(accounts: try await store.accounts())

        #expect(try await store.accounts().first?.threadState?.rawValue == "40")
        #expect(posts(transport).count == 1)
    }

    @Test("a conversation given to somebody elsewhere is taken; one not held is not fetched")
    func takesTheChange() async throws {
        let store = try await store()
        let key = try #require(try await store.accounts().first).accountKey
        try await store.setThreadState(StateToken(rawValue: "40"), accountKey: key)
        let (client, transport) = client([
            "Thread/changes": """
            {"accountId": "1", "oldState": "40", "newState": "42", "hasMoreChanges": false,
             "created": [], "updated": ["t1", "t99"], "destroyed": []}
            """,
            "Thread/get": """
            {"accountId": "1", "state": "42", "notFound": [],
             "list": [{"id": "t1", "emailIds": ["e1"], "assigneeId": "7"}]}
            """,
        ])

        let outcome = await DeltaSync(client: client, store: store)
            .pull(accounts: try await store.accounts())

        #expect(outcome.failures.isEmpty)
        #expect(outcome.accountsWithNewMail == [key])
        #expect(try await store.assigneeID(threadID: "t1", accountKey: key) == "7")
        #expect(try await store.accounts().first?.threadState?.rawValue == "42")
        #expect(posts(transport).contains { $0.contains("t99") } == false)
    }

    @Test("an account whose conversations alone moved is pulled")
    func threadTokenCounts() throws {
        func moved(thread: String, held: String?) throws -> Bool {
            let json = """
                {"@type": "StateChange",
                 "changed": {"1": {"Email": "5", "Thread": "\(thread)"}}}
                """
            let account = AccountSnapshot(
                accountKey: "a", accountID: AccountID("1"), name: "A",
                emailState: StateToken(rawValue: "5"),
                threadState: held.map(StateToken.init(rawValue:)))
            return try MailSyncService.accountsThatMoved(
                JSONDecoder().decode(StateChange.self, from: Data(json.utf8)), accounts: [account]
            ).isEmpty == false
        }

        #expect(try moved(thread: "42", held: "40"))
        #expect(try moved(thread: "40", held: "40") == false)
        #expect(try moved(thread: "42", held: nil))
    }
}

extension FakeMailServer {
    /// A plain session with one account, "1".
    fileprivate static let session = Data(
        """
        {"capabilities": {"urn:ietf:params:jmap:core": {
            "maxSizeUpload": 1, "maxConcurrentUpload": 1, "maxSizeRequestObject": 1000000,
            "maxConcurrentRequests": 4, "maxCallsInRequest": 32, "maxObjectsInGet": 500,
            "maxObjectsInSet": 500, "collationAlgorithms": []}},
         "accounts": {"1": {"name": "Mine", "isPersonal": true, "isReadOnly": false,
            "accountCapabilities": {"urn:ietf:params:jmap:mail": {}}}},
         "primaryAccounts": {"urn:ietf:params:jmap:mail": "1"}, "username": "u",
         "apiUrl": "https://fake.test/jmap/api",
         "downloadUrl": "https://fake.test/d/{accountId}/{blobId}/{name}",
         "uploadUrl": "https://fake.test/u/{accountId}",
         "eventSourceUrl": "https://fake.test/e", "state": "1"}
        """.utf8)
}

import Foundation
import JMAPKit
import JMAPTestSupport
import Testing

@testable import PLMailCore

/// The assistant (#25): a job is followed to its end, a stopped one is dropped
/// on the server, and nothing a model wrote is in a message unasked.
@MainActor
@Suite("The assistant")
struct AssistantTests {
    /// Answers each `AiJob/set` and `AiJob/get` with the next of what it was
    /// given, the last one over and over.
    private final class Server: @unchecked Sendable {
        struct State {
            var answers: [[String: Any]]
            var failing = 0
            var asked: [[String: Any]] = []
            var stopped: [String] = []
        }

        // A lock of its own rather than a `Mutex`: JSON as `[String: Any]` may
        // not leave one.
        private let lock = NSLock()
        private var state: State

        init(_ answers: [[String: Any]]) {
            state = State(answers: answers)
        }

        func withLock<T>(_ body: (inout State) throws -> T) rethrows -> T {
            lock.lock()
            defer { lock.unlock() }
            return try body(&state)
        }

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
            return try withLock { state in
                let responses = try calls.map { call -> [Any] in
                    let name = call[0] as? String ?? ""
                    let arguments = call[1] as? [String: Any] ?? [:]
                    if let ids = arguments["destroy"] as? [String] {
                        state.stopped += ids
                        return [name, ["accountId": "1", "destroyed": ids], call[2]]
                    }
                    if name == "AiJob/get", state.failing > 0 {
                        state.failing -= 1
                        throw URLError(.networkConnectionLost)
                    }
                    let next =
                        state.answers.count > 1 ? state.answers.removeFirst() : state.answers[0]
                    if name == "AiJob/get" {
                        return [name, ["accountId": "1", "list": [next]], call[2]]
                    }
                    let create = (arguments["create"] as? [String: Any])?["job"] as? [String: Any]
                    state.asked.append(create ?? [:])
                    let key = next["type"] == nil ? "created" : "notCreated"
                    return [name, ["accountId": "1", key: ["job": next]], call[2]]
                }
                return try JSONSerialization.data(
                    withJSONObject: ["methodResponses": responses, "sessionState": "1"])
            }
        }

        static let session = Data(
            """
            {"capabilities": {"urn:ietf:params:jmap:core": {
                "maxSizeUpload": 1, "maxConcurrentUpload": 1, "maxSizeRequestObject": 1000000,
                "maxConcurrentRequests": 4, "maxCallsInRequest": 32, "maxObjectsInGet": 500,
                "maxObjectsInSet": 500, "collationAlgorithms": []},
              "urn:plmail:params:jmap:ai": {"features": {"summary": {"minMessages": 2},
                "translation": {"language": null},
                "writing": {"tasks": ["reply", "formal"], "systemPrompt": "Be brief."}}}},
             "accounts": {"1": {"name": "Me", "isPersonal": true, "isReadOnly": false,
                "accountCapabilities": {"urn:ietf:params:jmap:mail": {}}}},
             "primaryAccounts": {"urn:ietf:params:jmap:mail": "1"}, "username": "u",
             "apiUrl": "https://fake.test/jmap/api",
             "downloadUrl": "https://fake.test/d/{accountId}/{blobId}/{name}",
             "uploadUrl": "https://fake.test/u/{accountId}",
             "eventSourceUrl": "https://fake.test/e", "state": "1"}
            """.utf8)
    }

    private nonisolated static func job(
        _ status: String, _ text: String = "", _ result: [String: Any]? = nil,
        error: String? = nil
    ) -> [String: Any] {
        [
            "id": "j1", "status": status, "text": text, "result": result ?? NSNull(),
            "error": error ?? NSNull(),
        ]
    }

    private func reader(_ server: Server) -> ReaderAssistant {
        ReaderAssistant(
            assistant: Assistant(client: server.client, interval: .milliseconds(2)),
            threadID: "t1", accountID: AccountID("1"), language: "en")
    }

    private func until(_ holds: @MainActor () -> Bool) async throws {
        for _ in 0..<2000 {
            if holds() { return }
            try await Task.sleep(for: .milliseconds(2))
        }
        Issue.record("It never came to that.")
    }

    // MARK: - Following a job

    @Test("every word that arrives is shown, and the finished answer last")
    func follows() async throws {
        let server = Server([
            Self.job("waiting"), Self.job("generating", "Tom"),
            Self.job("done", "Tom", ["text": "Tom asks.", "fresh": true]),
        ])
        var seen: [AssistantAnswer] = []
        await Assistant(client: server.client, interval: .milliseconds(2))
            .start(.summary(threadID: "t1", full: false), accountID: AccountID("1")) {
                seen.append($0)
            }
            .finish()
        #expect(seen.map(\.text) == ["", "Tom", "Tom asks."])
        #expect(seen.map(\.status) == [.waiting, .generating, .done])
    }

    @Test("a lost request does not lose the answer")
    func survivesMisses() async throws {
        let server = Server([Self.job("waiting"), Self.job("done", "", ["text": "Here."])])
        server.withLock { $0.failing = Assistant.patience - 1 }
        let reader = reader(server)
        reader.summarise()
        try await until { reader.summary?.isRunning == false }
        #expect(reader.summary?.text == "Here.")
    }

    @Test("a refusal is an answer, by the server's word for it")
    func refusal() async throws {
        let server = Server([["type": "invalidProperties", "reason": "tooShort"]])
        let reader = reader(server)
        reader.summarise()
        try await until { reader.summary?.status == .failed }
        #expect(reader.summary?.failure == "tooShort")
    }

    // MARK: - The conversation

    @Test("a kept summary is there at once, and a missing one is not a failure")
    func stored() async throws {
        let kept = Server([Self.job("done", "", ["text": "Kept.", "fresh": false])])
        let one = reader(kept)
        await one.open(messages: 2)
        #expect(one.summary?.text == "Kept.")
        #expect(one.summary?.isStale == true)
        #expect(kept.withLock { $0.asked.first?["onlyStored"] as? Bool } == true)

        let other = reader(Server([Self.job("failed", error: "notStored")]))
        await other.open(messages: 2)
        #expect(other.summary == nil)
        #expect(other.offersSummary(ofMessages: 2))
    }

    @Test("one message is not summarised, and not asked about")
    func tooShort() async {
        let server = Server([Self.job("done", "", ["text": "Kept."])])
        let reader = reader(server)
        await reader.open(messages: 1)
        #expect(reader.offersSummary(ofMessages: 1) == false)
        #expect(reader.summary == nil)
        #expect(server.withLock { $0.asked.isEmpty })
    }

    @Test("stopping drops the job, even before the server has named it")
    func stops() async throws {
        let server = Server([Self.job("generating", "Tom")])
        let early = reader(server)
        early.summarise()
        early.stopSummary()
        try await until { server.withLock { $0.stopped == ["j1"] } }
        #expect(early.summary == nil)

        let late = reader(server)
        late.summarise()
        try await until { late.summary?.text == "Tom" }
        late.stopSummary()
        try await until { server.withLock { $0.stopped.count == 2 } }
        #expect(late.summary == nil)
    }

    @Test("leaving lets the server finish")
    func leaves() async throws {
        let server = Server([Self.job("generating", "Tom")])
        let reader = reader(server)
        reader.summarise()
        try await until { reader.summary?.text == "Tom" }
        reader.leave()
        try await Task.sleep(for: .milliseconds(30))
        #expect(server.withLock { $0.stopped.isEmpty })
        #expect(reader.summary == nil)
    }

    @Test("a translation is asked for once and kept while the original is read")
    func translates() async throws {
        let server = Server([Self.job("done", "", ["text": "Hello", "fromLabel": "French"])])
        let reader = reader(server)
        reader.translate("e1")
        #expect(reader.isTranslated("e1"))
        try await until { reader.translation(of: "e1")?.status == .done }
        reader.showOriginal("e1")
        #expect(reader.isTranslated("e1") == false)
        reader.translate("e1")
        #expect(reader.translation(of: "e1")?.text == "Hello")
        #expect(server.withLock { $0.asked.count } == 1)
    }

    @Test("a failed translation is asked for again")
    func retriesTranslation() async throws {
        let server = Server([
            Self.job("failed", error: "timeout"), Self.job("done", "", ["text": "Hello"]),
        ])
        let reader = reader(server)
        reader.translate("e1")
        try await until { reader.translation(of: "e1")?.status == .failed }
        reader.translate("e1")
        try await until { reader.translation(of: "e1")?.status == .done }
    }

    // MARK: - Writing

    private func composer(_ server: Server, signed: Bool = false) async throws -> ComposeModel {
        let model = ComposeModel(
            kind: .new, accountKey: "nas.local/1", accountID: AccountID("1"),
            client: server.client,
            store: SyncStore(modelContainer: MailStack.makeContainer(inMemory: true)),
            outbox: Outbox(serverID: "test-\(UUID().uuidString)"))
        model.readWritingHelp(.init(tasks: ["reply", "formal"], systemPrompt: "Be brief."))
        if signed {
            model.appendedSignature = "\n\n-- \nAda"
            model.body = AttributedString("\n\n-- \nAda")
        }
        return model
    }

    private func write(_ text: String, above model: ComposeModel) {
        model.body = AttributedString(text) + model.body
    }

    @Test("a rewrite takes the text's place, leaves the signature, and can be taken back")
    func rewrites() async throws {
        let server = Server([Self.job("done", "", ["text": "Dear Tom, yes.\n"])])
        let model = try await composer(server, signed: true)
        write("hey tom yes", above: model)
        let help = try #require(model.writingHelp)

        await help.ask(for: "formal")
        try await until { help.hasText }
        let input = server.withLock { $0.asked.first?["input"] as? [String: String] }
        #expect(input?["draft"] == "hey tom yes")
        #expect(input?["systemPrompt"] == nil)
        #expect(String(model.body.characters) == "hey tom yes\n\n-- \nAda")

        model.acceptWritingHelp()
        #expect(String(model.body.characters) == "Dear Tom, yes.\n\n-- \nAda")
        #expect(help.answer == nil)
        model.undoRewrite()
        #expect(String(model.body.characters) == "hey tom yes\n\n-- \nAda")
        #expect(model.canUndoRewrite == false)
    }

    @Test("a rewrite written on in cannot be taken back over what was added")
    func keepsWhatWasAdded() async throws {
        let model = try await composer(Server([Self.job("done", "", ["text": "Yes."])]))
        write("yes", above: model)
        let help = try #require(model.writingHelp)
        await help.ask(for: "formal")
        try await until { help.hasText }
        model.acceptWritingHelp()
        #expect(model.canUndoRewrite)
        model.body.append(AttributedString(" And no."))
        #expect(model.canUndoRewrite == false)
    }

    @Test("a drafted reply goes under what is written")
    func inserts() async throws {
        let model = try await composer(
            Server([Self.job("done", "", ["text": "It is on its way."])]), signed: true)
        write("Hi Tom,\n", above: model)
        let help = try #require(model.writingHelp)
        help.note = ""
        await help.ask(for: "reply")
        try await until { help.hasText }
        model.acceptWritingHelp()
        #expect(String(model.body.characters) == "Hi Tom,\n\nIt is on its way.\n\n-- \nAda")
        #expect(model.canUndoRewrite == false)
    }

    @Test("nothing to work from is said without asking")
    func nothingToWorkFrom() async throws {
        let server = Server([Self.job("done", "", ["text": "?"])])
        let model = try await composer(server, signed: true)
        let help = try #require(model.writingHelp)
        await help.ask(for: "reply")
        #expect(help.answer?.failure == "empty")
        #expect(server.withLock { $0.asked.isEmpty })
    }

    @Test("what had arrived when it was stopped can still be used")
    func stopsWriting() async throws {
        let server = Server([Self.job("generating", "Dear")])
        let model = try await composer(server)
        write("hey", above: model)
        let help = try #require(model.writingHelp)
        await help.ask(for: "formal")
        try await until { help.answer?.text == "Dear" }
        #expect(help.hasText == false)
        help.stop()
        #expect(help.hasText)
        try await until { server.withLock { $0.stopped == ["j1"] } }
    }
}

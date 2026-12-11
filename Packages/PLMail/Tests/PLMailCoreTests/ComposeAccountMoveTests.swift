import Foundation
import JMAPKit
import JMAPTestSupport
import Testing

@testable import PLMailCore

/// Changing From to an address of another account moves the message there
/// (pl_mail_android#178): files held on the server are copied with
/// Blob/copy instead of refusing the change.
@Suite("Compose account move")
@MainActor
struct ComposeAccountMoveTests {
    nonisolated private static let session = """
        {
          "capabilities": { "urn:ietf:params:jmap:core": {
              "maxSizeUpload": 50000000, "maxConcurrentUpload": 4, "maxSizeRequestObject": 10000000,
              "maxConcurrentRequests": 4, "maxCallsInRequest": 32, "maxObjectsInGet": 500,
              "maxObjectsInSet": 500, "collationAlgorithms": ["i;unicode-casemap"] } },
          "accounts": {
            "1": { "name": "work@example.org", "isPersonal": true, "isReadOnly": false,
                   "accountCapabilities": { "urn:ietf:params:jmap:mail": {} } },
            "2": { "name": "home@example.org", "isPersonal": true, "isReadOnly": false,
                   "accountCapabilities": { "urn:ietf:params:jmap:mail": {} } }
          },
          "primaryAccounts": { "urn:ietf:params:jmap:mail": "1" },
          "username": "me@example.org",
          "apiUrl": "https://nas.local/jmap/api",
          "downloadUrl": "https://nas.local/jmap/download/{accountId}/{blobId}/{name}",
          "uploadUrl": "https://nas.local/jmap/upload/{accountId}",
          "eventSourceUrl": "https://nas.local/jmap/eventsource",
          "state": "s0"
        }
        """

    private struct SilentContacts: ContactSource {
        func addresses(matching fragment: String) async -> [EmailAddress] { [] }
    }

    private func identity(_ id: String, _ email: String) -> Identity {
        var identity = Identity(id: IdentityID(id))
        identity.email = email
        identity.name = email
        return identity
    }

    private func model(copies: String) async throws -> (ComposeModel, MockTransport) {
        let store = SyncStore(modelContainer: MailStack.makeContainer(inMemory: true))
        try await store.syncAccounts(
            session: try JSONDecoder().decode(Session.self, from: Data(Self.session.utf8)),
            serverID: "nas.local")
        try await store.replaceIdentities(
            [identity("i1", "work@example.org")], accountKey: "nas.local/1")
        try await store.replaceIdentities(
            [identity("i2", "home@example.org")], accountKey: "nas.local/2")

        let transport = MockTransport { request in
            if request.url?.path().contains(".well-known") == true {
                return (Data(Self.session.utf8), MockTransport.response(for: request))
            }
            let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            let account = body.contains(#""accountId":"2""#) ? "2" : "1"
            let email = account == "2" ? "home@example.org" : "work@example.org"
            let answer =
                body.contains("Blob/copy")
                ? #"{"methodResponses":[["Blob/copy",\#(copies),"c0"]]}"#
                : #"{"methodResponses":[["Identity/get",{"accountId":"\#(account)","state":"s1","list":[{"id":"i\#(account)","name":"\#(email)","email":"\#(email)","mayDelete":true}],"notFound":[]},"c0"]]}"#
            return (Data(answer.utf8), MockTransport.response(for: request))
        }

        let model = ComposeModel(
            kind: .new, accountKey: "nas.local/1", accountID: AccountID("1"),
            client: JMAPClient(
                discoveryURL: URL(string: "https://nas.local/.well-known/jmap")!,
                credential: .appPassword("plmail_test"), transport: transport),
            store: store, outbox: Outbox(serverID: "test-\(UUID().uuidString)"),
            contacts: SilentContacts(),
            order: AccountOrder(
                defaults: try #require(UserDefaults(suiteName: "move-\(UUID().uuidString)"))))
        await model.load()
        return (model, transport)
    }

    private func settle(_ model: ComposeModel) async {
        for _ in 0..<200 where model.isMovingAccount {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test("files held on the server are copied, and the message moves")
    func moves() async throws {
        let (model, transport) = try await model(
            copies: #"{"fromAccountId":"1","accountId":"2","copied":{"b1":"c9"},"notCopied":null}"#)
        let work = try #require(model.identities.first { $0.accountKey == "nas.local/1" })
        let home = try #require(model.identities.first { $0.accountKey == "nas.local/2" })
        model.selectIdentity(work)
        model.attachments = [
            .init(name: "held.pdf", type: "application/pdf", size: 3, blobID: BlobID("b1")),
            .init(
                name: "here.txt", type: "text/plain", size: 2, data: Data("hi".utf8),
                blobID: BlobID("u1")),
        ]

        model.selectIdentity(home)
        await settle(model)

        #expect(model.selectedIdentity?.accountKey == "nas.local/2")
        #expect(model.attachments.map(\.blobID) == [BlobID("c9"), nil])
        #expect(model.identityRefusal == nil)
        let copy = try #require(
            transport.recorded.first {
                String(decoding: $0.body ?? Data(), as: UTF8.self).contains("Blob/copy")
            })
        let sent = String(decoding: copy.body ?? Data(), as: UTF8.self)
        #expect(sent.contains(#""fromAccountId":"1""#) && sent.contains(#""accountId":"2""#))
    }

    @Test("a file that cannot be copied keeps the message where it was")
    func refused() async throws {
        let (model, _) = try await model(
            copies:
                #"{"fromAccountId":"1","accountId":"2","copied":null,"notCopied":{"b1":{"type":"blobNotFound"}}}"#
        )
        let work = try #require(model.identities.first { $0.accountKey == "nas.local/1" })
        let home = try #require(model.identities.first { $0.accountKey == "nas.local/2" })
        model.selectIdentity(work)
        model.attachments = [
            .init(name: "held.pdf", type: "application/pdf", size: 3, blobID: BlobID("b1"))
        ]

        model.selectIdentity(home)
        await settle(model)

        #expect(model.selectedIdentity?.accountKey == "nas.local/1")
        #expect(model.attachments.first?.blobID == BlobID("b1"))
        #expect(model.identityRefusal?.contains("held.pdf") == true)
    }
}

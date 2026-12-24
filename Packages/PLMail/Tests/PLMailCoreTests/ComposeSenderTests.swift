import Foundation
import JMAPKit
import JMAPTestSupport
import Testing

@testable import PLMailCore

/// Who a message is written from (#21): one identity per name, the one a mail
/// came in for, a typed catch-all address, and a draft that keeps all of them.
@Suite("Compose sender")
@MainActor
struct ComposeSenderTests {
    nonisolated private static let session = """
        {
          "capabilities": { "urn:ietf:params:jmap:core": {
              "maxSizeUpload": 50000000, "maxConcurrentUpload": 4, "maxSizeRequestObject": 10000000,
              "maxConcurrentRequests": 4, "maxCallsInRequest": 32, "maxObjectsInGet": 500,
              "maxObjectsInSet": 500, "collationAlgorithms": ["i;unicode-casemap"] } },
          "accounts": { "1": { "name": "me", "isPersonal": true, "isReadOnly": false,
            "accountCapabilities": { "urn:ietf:params:jmap:mail": {
              "catchAllDomains": ["shop.example"], "draftIdentity": true } } } },
          "primaryAccounts": { "urn:ietf:params:jmap:mail": "1" },
          "username": "me",
          "apiUrl": "https://nas.local/jmap/api",
          "downloadUrl": "https://nas.local/jmap/download/{accountId}/{blobId}/{name}",
          "uploadUrl": "https://nas.local/jmap/upload/{accountId}",
          "eventSourceUrl": "https://nas.local/jmap/eventsource",
          "state": "s0"
        }
        """

    nonisolated private static let identities = """
        [{"id":"9","name":"Ada","email":"ada@example.org","textSignature":"Ada"},
         {"id":"9-nTmlnaHQ","name":"Night","email":"ada@example.org","textSignature":"Ada"},
         {"id":"10","name":"Office","email":"office@example.org"}]
        """

    /// Two addresses with default lists: the first follows the account's.
    nonisolated private static let identitiesWithDefaults = """
        [{"id":"9","name":"Ada","email":"ada@example.org","bccInherited":true,
          "bcc":[{"email":"archive@example.org"}],
          "replyToInherited":true,"replyTo":[{"name":"Team","email":"team@example.org"}]},
         {"id":"10","name":"Office","email":"office@example.org","bccInherited":false,
          "bcc":[{"email":"boss@example.org"}],"replyToInherited":false,"replyTo":null}]
        """

    private struct SilentContacts: ContactSource {
        func addresses(matching fragment: String) async -> [EmailAddress] { [] }
    }

    private func model(
        _ kind: ComposeModel.Kind = .new, identities: String = Self.identities
    ) async throws -> (ComposeModel, MockTransport) {
        let store = SyncStore(modelContainer: MailStack.makeContainer(inMemory: true))
        try await store.syncAccounts(
            session: try JSONDecoder().decode(Session.self, from: Data(Self.session.utf8)),
            serverID: "nas.local")
        try await store.replaceIdentities(
            try JSONDecoder().decode([Identity].self, from: Data(identities.utf8)),
            accountKey: "nas.local/1")
        var drafts = Mailbox(id: MailboxID("d"))
        drafts.name = "Drafts"
        drafts.role = .drafts
        _ = try await store.replaceMailboxes(
            [drafts], accountKey: "nas.local/1", state: StateToken(rawValue: "1"))

        let transport = MockTransport { request in
            if request.url?.path().contains(".well-known") == true {
                return (Data(Self.session.utf8), MockTransport.response(for: request))
            }
            let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            let answer =
                if body.contains("Email/get") {
                    #"{"methodResponses":[["Email/get",{"accountId":"1","state":"1","notFound":[],"list":[{"id":"7","threadId":"t","subject":"Hi","from":[{"name":"Night","email":"ada@example.org"}],"replyTo":[{"email":"desk@example.org"}],"replyAllCc":[],"replyFrom":{"id":"9-nTmlnaHQ","name":"Night","email":"ada@example.org"}}]},"c0"]]}"#
                } else if body.contains("Email/set") {
                    #"{"methodResponses":[["Email/set",{"accountId":"1","newState":"2","created":{"draft":{"id":"7"}}},"c0"]]}"#
                } else {
                    #"{"methodResponses":[["Identity/get",{"accountId":"1","state":"s1","list":\#(identities),"notFound":[]},"c0"]]}"#
                }
            return (Data(answer.utf8), MockTransport.response(for: request))
        }

        let model = ComposeModel(
            kind: kind, accountKey: "nas.local/1", accountID: AccountID("1"),
            client: JMAPClient(
                discoveryURL: URL(string: "https://nas.local/.well-known/jmap")!,
                credential: .appPassword("plmail_test"), transport: transport),
            store: store, outbox: Outbox(serverID: "sender-\(UUID().uuidString)"),
            contacts: SilentContacts())
        await model.load()

        return (model, transport)
    }

    private func message(answeredBy identity: Identity?) -> MessageSnapshot {
        var message = MessageSnapshot(
            emailID: "e1", accountKey: "nas.local/1", fromName: "Bo",
            fromAddress: "bo@example.org", to: [], cc: [], references: [], preview: "",
            isSeen: true, isFlagged: false, isDraft: false, hasBody: true, attachments: [],
            inlineParts: [])
        message.replyFrom = identity

        return message
    }

    @Test("The picker lists an address once per name, in the server's order")
    func oneRowPerName() async throws {
        let (model, _) = try await model()

        #expect(model.identities.map(\.identity.name) == ["Ada", "Night", "Office"])
        #expect(model.selectedIdentity?.identity.name == "Ada")
    }

    @Test("A reply opens on the identity the mail came in for, listed or not")
    func repliesFromTheAddressedIdentity() async throws {
        let (listed, _) = try await model(
            .reply(to: message(answeredBy: Identity(id: IdentityID("10"))), all: false))
        #expect(listed.selectedIdentity?.identity.email == "office@example.org")

        var caught = Identity(id: ComposeModel.identityID(forAddress: "yo@shop.example"))
        caught.name = "Ada"
        caught.email = "yo@shop.example"
        let (unlisted, _) = try await model(.reply(to: message(answeredBy: caught), all: false))
        #expect(unlisted.selectedIdentity?.identity.email == "yo@shop.example")
        #expect(unlisted.identities.first?.identity.email == "ada@example.org")

        let (primary, _) = try await model(.reply(to: message(answeredBy: nil), all: false))
        #expect(primary.selectedIdentity?.identity.id == IdentityID("9"))
    }

    @Test("A typed catch-all address has the server's id and stays in the picker")
    func typedAddress() async throws {
        // The server's own example, in docs/CLIENT_DEVELOPMENT.md.
        #expect(
            ComposeModel.identityID(forAddress: "yo@shop.example").rawValue
                == "addr-eW9Ac2hvcC5leGFtcGxl")
        #expect(ComposeModel.localPart(of: " Yo@elsewhere.example ") == "yo")
        #expect(ComposeModel.localPart(of: "two words").isEmpty)

        let (model, _) = try await model()
        let domain = try #require(model.catchAllDomains.first)
        #expect(domain.domain == "shop.example")

        #expect(model.selectTypedAddress("", at: domain) == false)
        #expect(model.selectTypedAddress("Yo", at: domain))
        #expect(model.selectedIdentity?.identity.email == "yo@shop.example")
        #expect(model.identities.contains { $0.identity.email == "yo@shop.example" })
    }

    @Test("A draft is saved with its sender, and reopens on it")
    func draftKeepsItsSender() async throws {
        let (written, transport) = try await model()
        written.subject = "Hi"
        await written.saveDraft()

        // From alone: still something the draft has to be told.
        let night = try #require(written.identities.first { $0.identity.name == "Night" })
        written.selectIdentity(night)
        await written.saveDraft()

        let saves = transport.recorded.compactMap(\.body)
            .map { String(decoding: $0, as: UTF8.self) }
            .filter { $0.contains("Email/set") }
        #expect(saves.count == 2)
        #expect(saves.first?.contains(#""identityId":"9""#) == true)
        #expect(saves.last?.contains(#""identityId":"9-nTmlnaHQ""#) == true)

        let (reopened, _) = try await model(.editDraft(emailID: "7"))
        #expect(reopened.selectedIdentity?.identity.name == "Night")
    }

    @Test("The address's default Bcc and Reply-To are filled in, and swapped with From")
    func defaultsFollowFrom() async throws {
        let (model, _) = try await model(identities: Self.identitiesWithDefaults)

        #expect(model.takesReplyTo)
        #expect(RecipientParsing.addresses(in: model.bcc).map(\.email) == ["archive@example.org"])
        #expect(RecipientParsing.addresses(in: model.replyTo).map(\.email) == ["team@example.org"])
        // Nothing the user did: not a draft to keep, and nothing to send.
        #expect(model.isEmpty)
        #expect(model.canSend == false)

        model.replyTo += "mine@example.org"
        model.to = "boss@example.org"
        let office = try #require(model.identities.first { $0.identity.name == "Office" })
        model.selectIdentity(office)

        // Office's Bcc already gets the mail, and its Reply-To is none.
        #expect(RecipientParsing.addresses(in: model.bcc).isEmpty)
        #expect(RecipientParsing.addresses(in: model.replyTo).map(\.email) == ["mine@example.org"])
        #expect(model.canSend)
    }

    @Test("A default taken out stays out")
    func removedDefault() async throws {
        let (model, transport) = try await model(identities: Self.identitiesWithDefaults)
        model.replyTo = ""
        model.selectIdentity(model.selectedIdentity)
        model.subject = "Hi"
        await model.saveDraft()

        #expect(model.replyTo.isEmpty)
        let save = transport.recorded.compactMap(\.body)
            .map { String(decoding: $0, as: UTF8.self) }.last { $0.contains("Email/set") }
        #expect(save?.contains("replyTo") == false)
        #expect(save?.contains("archive@example.org") == true)
    }

    @Test("A typed address follows the account's lists, not another address's exception")
    func typedAddressDefaults() async throws {
        let (model, _) = try await model(identities: Self.identitiesWithDefaults)
        let domain = try #require(model.catchAllDomains.first)

        #expect(model.selectTypedAddress("shop", at: domain))
        #expect(RecipientParsing.addresses(in: model.replyTo).map(\.email) == ["team@example.org"])
    }

    @Test("A draft reopens with its own Reply-To, and saves it")
    func draftKeepsItsReplyTo() async throws {
        let (model, transport) = try await model(
            .editDraft(emailID: "7"), identities: Self.identitiesWithDefaults)

        #expect(RecipientParsing.addresses(in: model.replyTo).map(\.email) == ["desk@example.org"])
        #expect(model.bcc.isEmpty)

        model.replyTo = ""
        await model.saveDraft()
        let save = transport.recorded.compactMap(\.body)
            .map { String(decoding: $0, as: UTF8.self) }.last { $0.contains("Email/set") }
        #expect(save?.contains(#""replyTo":null"#) == true)
    }

    @Test("A server without Reply-To is never sent one")
    func oldServer() async throws {
        let (model, transport) = try await model(.editDraft(emailID: "7"))
        #expect(model.takesReplyTo == false)

        model.subject = "Changed"
        await model.saveDraft()
        let save = transport.recorded.compactMap(\.body)
            .map { String(decoding: $0, as: UTF8.self) }.last { $0.contains("Email/set") }
        #expect(save?.contains("replyTo") == false)
    }
}

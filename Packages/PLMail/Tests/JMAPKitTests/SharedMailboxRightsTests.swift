import Foundation
import Testing

@testable import JMAPKit

/// A mailbox shared with the user carries its rights in the session
/// (pl_mail#598); one the user put away is left out, as on the web.
@Suite("Shared mailbox rights")
struct SharedMailboxRightsTests {
    static let sessionJSON = """
        {
          "capabilities": {
            "urn:ietf:params:jmap:core": {
              "maxSizeUpload": 50000000, "maxConcurrentUpload": 4,
              "maxSizeRequestObject": 10000000, "maxConcurrentRequests": 4,
              "maxCallsInRequest": 32, "maxObjectsInGet": 500, "maxObjectsInSet": 500,
              "collationAlgorithms": []
            }
          },
          "accounts": {
            "1": { "name": "me@example.org", "isPersonal": true, "isReadOnly": false,
                   "accountCapabilities": { "urn:ietf:params:jmap:mail": {} } },
            "2": { "name": "Support", "isPersonal": false, "isReadOnly": true,
                   "accountCapabilities": {
                     "urn:ietf:params:jmap:mail": {},
                     "urn:plmail:params:jmap:account": { "managed": true, "hidden": false },
                     "urn:plmail:params:jmap:shared-mailbox": {
                       "organisation": false,
                       "owner": { "id": "3", "name": "Sam Owner", "email": "sam@example.org" },
                       "mail": "read", "send": "none", "manage": false,
                       "mayFlag": true, "mayDraft": false, "maySend": false,
                       "addresses": [], "people": [] } } },
            "3": { "name": "Put away", "isPersonal": false, "isReadOnly": false,
                   "accountCapabilities": {
                     "urn:ietf:params:jmap:mail": {},
                     "urn:plmail:params:jmap:account": { "managed": true, "hidden": true },
                     "urn:plmail:params:jmap:shared-mailbox": { "mail": "organize" } } }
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

    private func session() throws -> Session {
        try JSONDecoder().decode(Session.self, from: Data(Self.sessionJSON.utf8))
    }

    @Test("The rights are read, and only on the shared account")
    func rights() throws {
        let session = try session()
        #expect(session.accounts[AccountID("1")]?.accountCapabilities.sharedMailbox == nil)
        let support = try #require(
            session.accounts[AccountID("2")]?.accountCapabilities.sharedMailbox)
        #expect(support.owner?.name == "Sam Owner")
        #expect(support.mayOrganize == false)
        #expect(support.mayFlag)
        #expect(support.isOrganisation == false)
    }

    @Test("Missing fields fall back to the narrowest rights")
    func defaults() throws {
        let partial = try #require(
            try session().accounts[AccountID("3")]?.accountCapabilities.sharedMailbox)
        #expect(partial.mayOrganize)
        #expect(partial.send == "none")
        #expect(partial.maySend == false)
    }

    @Test("A mailbox the user put away is not listed")
    func hidden() throws {
        let ids = try session().orderedAccounts.map(\.id.rawValue)
        #expect(ids.contains("2"))
        #expect(ids.contains("3") == false)
    }

    @Test("Policies: a switched-off feature reads off, an unlisted one on")
    func policies() throws {
        let json =
            #"{"features": {"labels": false, "groupware": true}, "mailboxes": {"add": "no"}}"#
        let policies = try JSONDecoder().decode(Policies.self, from: Data(json.utf8))
        #expect(policies.labels == false)
        #expect(policies.groupware)
        #expect(policies.ownSignature)
        #expect(Policies().labels)
    }
}

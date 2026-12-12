import Foundation
import JMAPKit
import Observation

/// Settings → Inboxes and tabs (pl_mail#1124): the unified inboxes, the inbox
/// tabs and their order. Every change goes to the server as it is made and
/// the lists are read back; a refusal is the server's sentence, kept in
/// ``failure`` for the screen to show. Nothing here checks a name or an icon.
@MainActor
@Observable
public final class InboxSettings {
    /// Every inbox, Other included, in the sidebar's order.
    public private(set) var inboxes: [UnifiedInbox] = []
    /// Every tab, switched off or not, in the strip's order.
    public private(set) var tabs: [InboxTabInfo] = []
    /// The icon names an inbox can carry, as the server lists them.
    public private(set) var icons: [String] = []
    public private(set) var hasInboxes = false
    public private(set) var hasTabs = false
    public private(set) var isLoaded = false
    /// The server's reason for the last refused change.
    public var failure: String?

    @ObservationIgnored private let client: JMAPClient
    /// Called after a change the rest of the app draws (the sidebar, the strip).
    @ObservationIgnored var onChange: (@MainActor () async -> Void)?

    public init(client: JMAPClient) {
        self.client = client
    }

    public func refresh() async {
        guard let session = try? await client.session(),
            let account = session.primaryMailAccountID
        else {
            isLoaded = true
            return
        }
        hasInboxes = session.capabilities.unifiedInboxes != nil
        hasTabs = session.capabilities.inboxTabs != nil
        icons =
            session.capabilities.unifiedInboxes?.objectValue?["icons"]?.arrayValue?
            .compactMap(\.stringValue) ?? []
        var builder = RequestBuilder(session: session)
        let inboxCall = hasInboxes ? builder.add(UnifiedInboxGet(accountID: account)) : nil
        let tabCall = hasTabs ? builder.add(InboxTabGet(accountId: account.rawValue)) : nil
        if let response = try? await client.send(builder) {
            if let inboxCall, let list = try? response.result(of: inboxCall).list {
                inboxes = list.sorted { ($0.sortOrder, $0.id) < ($1.sortOrder, $1.id) }
            }
            if let tabCall, let list = try? response.result(of: tabCall).list {
                tabs = list.sorted { $0.sortOrder < $1.sortOrder }
                TabNames.shared.replace(
                    with: Dictionary(
                        list.compactMap { tab in tab.name.map { (tab.id, $0) } },
                        uniquingKeysWith: { first, _ in first }))
            }
        }
        isLoaded = true
    }

    // MARK: Tabs

    @discardableResult
    public func createTab(named name: String) async -> Bool {
        await setTabs(create: ["t": ["name": .string(name)]])
    }

    @discardableResult
    public func renameTab(_ id: String, to name: String) async -> Bool {
        await setTabs(update: [id: ["name": .string(name)]])
    }

    @discardableResult
    public func setTab(_ id: String, enabled: Bool) async -> Bool {
        await setTabs(update: [id: ["isEnabled": .bool(enabled)]])
    }

    @discardableResult
    public func deleteTab(_ id: String) async -> Bool {
        await setTabs(destroy: [id])
    }

    /// Moves tabs as a list does; the server keeps Primary first.
    public func moveTabs(fromOffsets source: IndexSet, toOffset destination: Int) async {
        var order = tabs.map(\.id)
        order.move(fromOffsets: source, toOffset: destination)
        await setTabs(update: Self.positions(order))
    }

    // MARK: Inboxes

    @discardableResult
    public func createInbox(name: String, icon: String, accountIds: [String]) async -> Bool {
        await setInboxes(create: [
            "i": [
                "name": .string(name), "icon": .string(icon),
                "accountIds": .array(accountIds.map(JSONValue.string)),
            ]
        ])
    }

    /// Saves what changed; `accountIds` nil leaves them alone (Other).
    @discardableResult
    public func updateInbox(
        _ id: String, name: String?, icon: String, accountIds: [String]?
    ) async -> Bool {
        var patch: [String: JSONValue] = ["icon": .string(icon)]
        if let name { patch["name"] = .string(name) }
        if let accountIds { patch["accountIds"] = .array(accountIds.map(JSONValue.string)) }
        return await setInboxes(update: [id: patch])
    }

    @discardableResult
    public func deleteInbox(_ id: String) async -> Bool {
        await setInboxes(destroy: [id])
    }

    public func moveInboxes(fromOffsets source: IndexSet, toOffset destination: Int) async {
        var order = inboxes.map(\.id)
        order.move(fromOffsets: source, toOffset: destination)
        await setInboxes(update: Self.positions(order))
    }

    // MARK: Sending

    /// Every item's new place, so one request says the whole order.
    nonisolated static func positions(_ order: [String]) -> [String: [String: JSONValue]] {
        Dictionary(
            uniqueKeysWithValues: order.enumerated().map { ($1, ["sortOrder": .int($0)]) })
    }

    @discardableResult
    private func setTabs(
        create: [String: [String: JSONValue]]? = nil,
        update: [String: [String: JSONValue]]? = nil, destroy: [String]? = nil
    ) async -> Bool {
        await send { account in
            InboxTabSet(accountId: account, create: create, update: update, destroy: destroy)
        }
    }

    @discardableResult
    private func setInboxes(
        create: [String: [String: JSONValue]]? = nil,
        update: [String: [String: JSONValue]]? = nil, destroy: [String]? = nil
    ) async -> Bool {
        await send { account in
            UnifiedInboxSet(accountId: account, create: create, update: update, destroy: destroy)
        }
    }

    private func send<M: JMAPMethod>(_ make: (String) -> M) async -> Bool
    where M.Result == ObjectSetResult {
        failure = nil
        do {
            let session = try await client.session()
            guard let account = session.primaryMailAccountID?.rawValue else { return false }
            var builder = RequestBuilder(session: session)
            let call = builder.add(make(account))
            let result = try await client.send(builder).result(of: call)
            failure = result.refusal
        } catch {
            failure = error.localizedDescription
        }
        await refresh()
        await onChange?()
        return failure == nil
    }
}

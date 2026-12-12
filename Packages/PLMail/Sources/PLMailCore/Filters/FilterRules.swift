import Foundation
import JMAPKit
import Observation

/// The filters a person edits, kept on the server (pl_mail#1121): their own
/// and each managed shared mailbox's, in the order they are tried. Nothing
/// here decides what a filter may say; the server answers that, through
/// ``preview(_:)`` while editing and through the save itself.
@MainActor
@Observable
public final class FilterRules {
    public private(set) var rules: [MailRule] = []
    /// The shared mailboxes whose own filters the person edits.
    public private(set) var mailboxes: [String] = []
    /// The vocabulary the editor is built from.
    public private(set) var vocabulary = RulesCapability()
    public private(set) var tabs: [InboxTabInfo] = []
    public private(set) var integrations: [IntegrationInfo] = []
    public private(set) var isAvailable = false
    public private(set) var isLoaded = false
    /// The server's reason for the last refused change.
    public var failure: String?

    @ObservationIgnored private let client: JMAPClient

    public init(client: JMAPClient) {
        self.client = client
    }

    public func refresh() async {
        guard let session = try? await client.session() else { return }
        isAvailable =
            session.capabilities.rules != nil && (session.capabilities.policies?.rules ?? true)
        guard isAvailable else {
            isLoaded = true
            return
        }
        if let advertised = session.capabilities.rules { vocabulary = advertised }
        var builder = RequestBuilder(session: session)
        let get = builder.add(MailRuleGet())
        if let result = try? await client.send(builder).result(of: get) {
            rules = result.list.sorted {
                ($0.sortOrder, Int($0.id) ?? 0) < ($1.sortOrder, Int($1.id) ?? 0)
            }
            mailboxes = result.mailboxes ?? []
        }
        isLoaded = true
    }

    /// The tabs and connections actions can name; loaded when the editor opens.
    /// Every account answers with the same tabs. A server without either
    /// fails that call, and the editor offers none.
    public func loadChoices(accountId: String?) async {
        guard let session = try? await client.session() else { return }
        if let account = accountId ?? session.primaryMailAccountID?.rawValue {
            var builder = RequestBuilder(session: session)
            let get = builder.add(InboxTabGet(accountId: account))
            if let list = try? await client.send(builder).result(of: get).list {
                tabs = list.sorted { $0.sortOrder < $1.sortOrder }
            }
        }
        var builder = RequestBuilder(session: session)
        let get = builder.add(IntegrationGet())
        integrations =
            (try? await client.send(builder).result(of: get).list.filter(\.canUpload)) ?? []
    }

    /// The server's word on conditions being written: valid and how many
    /// messages they catch, or why not.
    public func preview(_ draft: FilterDraft) async -> MailRulePreview.Result? {
        guard let session = try? await client.session() else { return nil }
        var builder = RequestBuilder(session: session)
        let call = builder.add(
            MailRulePreview(
                conditions: draft.conditionsJSON, accountId: draft.accountId,
                ofMailbox: draft.ofMailbox))
        return try? await client.send(builder).result(of: call)
    }

    /// Creates the filter, or saves it over `id`. Returns whether it was taken.
    @discardableResult
    public func save(_ draft: FilterDraft, id: String?) async -> Bool {
        let set =
            id.map { MailRuleSet(update: [$0: draft.properties(creating: false)]) }
            ?? MailRuleSet(create: ["new": draft.properties(creating: true)])
        guard let result = await send(set) else { return false }
        let refusal = result.notCreated?["new"] ?? id.flatMap { result.notUpdated?[$0] }
        if let refusal {
            failure = refusal.description ?? refusal.type
            return false
        }
        await refresh()
        return true
    }

    public func setEnabled(_ enabled: Bool, id: String) async {
        guard let index = rules.firstIndex(where: { $0.id == id }) else { return }
        rules[index].isEnabled = enabled
        let result = await send(MailRuleSet(update: [id: ["isEnabled": .bool(enabled)]]))
        if result?.notUpdated?[id] != nil || result == nil { await refresh() }
    }

    public func delete(id: String) async {
        rules.removeAll { $0.id == id }
        let result = await send(MailRuleSet(destroy: [id]))
        if result?.notDestroyed?[id] != nil || result == nil { await refresh() }
    }

    /// The filters of one list: the person's own (nil) or a mailbox's.
    public func list(mailbox: String?) -> [MailRule] {
        rules.filter { mailbox == nil ? !$0.ofMailbox : ($0.ofMailbox && $0.accountId == mailbox) }
    }

    /// Puts one list's filters in this order: each gets its position as
    /// sortOrder. Each list has an order of its own.
    public func move(
        mailbox: String?, fromOffsets source: IndexSet, toOffset destination: Int
    ) async {
        var ordered = list(mailbox: mailbox)
        let moving = source.map { ordered[$0] }
        for index in source.sorted(by: >) { ordered.remove(at: index) }
        let before = source.filter { $0 < destination }.count
        ordered.insert(contentsOf: moving, at: destination - before)
        var update: [String: [String: JSONValue]] = [:]
        for (position, rule) in ordered.enumerated() where rule.sortOrder != position {
            update[rule.id] = ["sortOrder": .int(position)]
        }
        let others = rules.filter { rule in !ordered.contains { $0.id == rule.id } }
        rules =
            others
            + ordered.enumerated().map { position, rule in
                var rule = rule
                rule.sortOrder = position
                return rule
            }
        guard !update.isEmpty else { return }
        let result = await send(MailRuleSet(update: update))
        if result == nil || !(result?.notUpdated ?? [:]).isEmpty { await refresh() }
    }

    /// Applies the filter to mail already there; progress shows on refresh.
    public func run(id: String) async {
        guard let session = try? await client.session() else { return }
        var builder = RequestBuilder(session: session)
        let call = builder.add(MailRuleRun(ids: [id]))
        do {
            let result = try await client.send(builder).result(of: call)
            if let refusal = result.notQueued?[id] { failure = refusal.description ?? refusal.type }
        } catch {
            failure = error.localizedDescription
        }
        await refresh()
    }

    private func send(_ set: MailRuleSet) async -> MailRuleSet.Result? {
        do {
            var builder = RequestBuilder(session: try await client.session())
            let call = builder.add(set)
            return try await client.send(builder).result(of: call)
        } catch {
            failure = error.localizedDescription
            return nil
        }
    }
}

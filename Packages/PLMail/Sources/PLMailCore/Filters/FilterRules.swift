import Foundation
import JMAPKit
import Observation

/// The person's own filters, kept on the server (pl_mail#1121), in the order
/// they are tried.
@MainActor
@Observable
public final class FilterRules {
    public private(set) var rules: [MailRule] = []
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
        var builder = RequestBuilder(session: session)
        let get = builder.add(MailRuleGet())
        if let list = try? await client.send(builder).result(of: get).list {
            rules = list.sorted {
                ($0.sortOrder, Int($0.id) ?? 0) < ($1.sortOrder, Int($1.id) ?? 0)
            }
        }
        isLoaded = true
    }

    /// Creates the filter, or saves it over `id`. Returns whether it was taken.
    @discardableResult
    public func save(_ draft: FilterDraft, id: String?) async -> Bool {
        let set =
            id.map { MailRuleSet(update: [$0: draft.properties]) }
            ?? MailRuleSet(create: ["new": draft.properties])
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

    /// Puts the filters in this order: each gets its position as sortOrder.
    public func move(fromOffsets source: IndexSet, toOffset destination: Int) async {
        var ordered = rules
        let moving = source.map { ordered[$0] }
        for index in source.sorted(by: >) { ordered.remove(at: index) }
        let before = source.filter { $0 < destination }.count
        ordered.insert(contentsOf: moving, at: destination - before)
        var update: [String: [String: JSONValue]] = [:]
        for (position, rule) in ordered.enumerated() where rule.sortOrder != position {
            update[rule.id] = ["sortOrder": .int(position)]
        }
        rules = ordered.enumerated().map { position, rule in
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

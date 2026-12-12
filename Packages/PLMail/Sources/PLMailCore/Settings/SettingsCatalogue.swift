import Foundation
import JMAPKit
import Observation

/// Every setting of the web, as the server describes it (pl_mail#1030): what
/// the settings screens are built from. Holds no rule about any value — the
/// server checks each one and its refusal is shown under the row, in the
/// person's language.
@MainActor
@Observable
public final class SettingsCatalogue {
    public private(set) var settings: [CatalogueSetting] = []
    public private(set) var tree: [CatalogueArea] = []
    public private(set) var isAvailable = false
    public private(set) var serverVersion: String?
    /// The server's sentence for a row whose last value it refused.
    public private(set) var refusals: [String: String] = [:]
    /// Rows with a write on its way.
    public private(set) var saving: Set<String> = []
    @ObservationIgnored private var state: String?
    @ObservationIgnored private let client: JMAPClient
    /// Told after a value is stored, so what reads the typed Preferences —
    /// the list, the composer — follows at once.
    @ObservationIgnored public var onChange: @MainActor () async -> Void = {}

    public init(client: JMAPClient) {
        self.client = client
    }

    public func refresh() async {
        guard let session = try? await client.session() else { return }
        guard let capability = session.capabilities.userSettings else {
            isAvailable = false
            return
        }
        isAvailable = true
        serverVersion = capability.serverVersion
        var builder = RequestBuilder(session: session)
        let get = builder.add(UserSettingsGet())
        guard let result = try? await client.send(builder).result(of: get) else { return }
        guard result.state != state || settings.isEmpty else { return }
        state = result.state
        settings = result.list
        tree = result.tree
    }

    public func setting(_ id: String) -> CatalogueSetting? {
        settings.first { $0.id == id }
    }

    /// The settings of one card, in the server's order.
    public func settings(inCard card: String) -> [CatalogueSetting] {
        settings.filter { $0.card == card }
    }

    /// The editor a page consists of, when its only setting is a link to one.
    public func soleScreen(of page: CatalogueArea.Page) -> String? {
        let all = page.cards.flatMap { settings(inCard: $0.id) }
        guard all.count == 1, let only = all.first, only.type == "link" else { return nil }
        return only.screen
    }

    /// The settings whose text matches every word of the query, as the web's
    /// settings search matches: case and accents ignored.
    public func search(_ query: String) -> [CatalogueSetting] {
        settings.filter { $0.matches(query) }
    }

    /// Sends one value. Shown at once; put back, with the server's reason
    /// under the row, if refused.
    public func set(_ id: String, to value: JSONValue) async {
        guard let index = settings.firstIndex(where: { $0.id == id }) else { return }
        let before = settings[index].value
        settings[index].value = value
        refusals[id] = nil
        saving.insert(id)
        defer { saving.remove(id) }

        do {
            var builder = RequestBuilder(session: try await client.session())
            let set = builder.add(UserSettingsSet(id: id, value: value))
            let result = try await client.send(builder).result(of: set)
            if let refusal = result.notUpdated?[id] {
                settings[index].value = before
                refusals[id] = refusal.description ?? refusal.type
                return
            }
            if let stored = result.updated?[id] ?? nil, let storedValue = stored.value {
                settings[index].value = storedValue
            }
            state = result.newState ?? state
            await onChange()
        } catch {
            settings[index].value = before
            refusals[id] = String(localized: "Couldn't reach your server.", bundle: .module)
        }
    }
}

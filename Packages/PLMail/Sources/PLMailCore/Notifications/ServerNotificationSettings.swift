import Foundation
import JMAPKit
import Observation

/// The notification switches the server keeps for the user (pl_mail#369),
/// the same on the web and every device. Read on each sync and when the
/// settings screen opens; written whole on every change.
@MainActor
@Observable
public final class ServerNotificationSettings {
    /// The switches that are on; nil until read, or on a server without them.
    public private(set) var scopes: Set<String>?
    public private(set) var failure: String?

    @ObservationIgnored private let client: JMAPClient
    @ObservationIgnored private let preferences: NotificationPreferences

    public init(client: JMAPClient, preferences: NotificationPreferences = .shared) {
        self.client = client
        self.preferences = preferences
        scopes = preferences.policy.serverScopes
    }

    public func refresh() async {
        guard let session = try? await client.session() else { return }
        guard session.capabilities.notifications != nil else {
            scopes = nil
            preferences.setServerScopes(nil)
            return
        }
        var builder = RequestBuilder(session: session)
        let get = builder.add(NotificationSettingsGet())
        guard let settings = try? await client.send(builder).result(of: get).list.first else {
            return
        }
        scopes = Set(settings.scopes)
        preferences.setServerScopes(scopes)
    }

    public func isOn(_ key: String) -> Bool { scopes?.contains(key) ?? false }

    public func set(_ key: String, on: Bool) async {
        var next = scopes ?? []
        if on { next.insert(key) } else { next.remove(key) }
        let previous = scopes
        scopes = next
        preferences.setServerScopes(next)
        do {
            var builder = RequestBuilder(session: try await client.session())
            let set = builder.add(NotificationSettingsSet(scopes: next.sorted()))
            if let refusal = try await client.send(builder).result(of: set).notUpdated?.values.first
            {
                throw TemplateRefusal(description: refusal.description ?? refusal.type)
            }
            failure = nil
        } catch {
            scopes = previous
            preferences.setServerScopes(previous)
            failure = error.localizedDescription
        }
    }
}

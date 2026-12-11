import Foundation
import JMAPKit

/// Keeps the device's list of senders whose images load in step with the
/// server's (pl_mail#934), so the phone and the browser agree. The local
/// list stays the one the reader asks, so it answers offline; the server's
/// is fetched over it whenever the reader or Settings opens.
@MainActor
public final class TrustedSenders {
    private let client: JMAPClient
    private let policy: RemoteContentPolicy
    private var lastRefresh: ContinuousClock.Instant?

    public init(client: JMAPClient, policy: RemoteContentPolicy = RemoteContentPolicy()) {
        self.client = client
        self.policy = policy
    }

    /// Fetches the server's list and the "always show" switch. Quietly
    /// keeps the local list on a server without remote images.
    public func refresh(atMostEvery interval: Duration? = nil) async {
        if let interval, let lastRefresh, ContinuousClock.now - lastRefresh < interval { return }
        lastRefresh = .now
        guard let session = try? await client.session() else { return }
        guard let capability = session.capabilities.remoteImages else { return }
        policy.setAlwaysShowImages(capability.alwaysShowImages)
        var builder = RequestBuilder(session: session)
        let get = builder.add(TrustedImageSenderGet())
        guard let list = try? await client.send(builder).result(of: get).list else { return }
        policy.replace(with: list.map(\.address))
    }

    public func trust(_ sender: String?) async {
        policy.allow(sender: sender)
        guard let sender, sender.isEmpty == false else { return }
        await send(TrustedImageSenderSet(trust: [sender.lowercased()]))
    }

    /// Stops trusting a sender, whatever entry trusted them.
    public func distrust(_ sender: String) async {
        policy.revoke(sender: sender)
        await send(TrustedImageSenderSet(distrust: [sender.lowercased()]))
    }

    /// Removes one entry of the list as it stands (an address, pattern or
    /// domain), by its id on the server.
    public func remove(entry: String) async {
        policy.revoke(sender: entry)
        guard let session = try? await client.session(), session.capabilities.remoteImages != nil
        else { return }
        var builder = RequestBuilder(session: session)
        let get = builder.add(TrustedImageSenderGet())
        guard let list = try? await client.send(builder).result(of: get).list else { return }
        let ids = list.filter { $0.address.lowercased() == entry.lowercased() }.map(\.id)
        guard ids.isEmpty == false else { return }
        await send(TrustedImageSenderSet(destroy: ids))
    }

    public func distrustAll() async {
        let all = policy.allowedSenders()
        policy.revokeAll()
        guard all.isEmpty == false else { return }
        await send(TrustedImageSenderSet(distrust: all))
    }

    private func send(_ method: TrustedImageSenderSet) async {
        guard let session = try? await client.session(), session.capabilities.remoteImages != nil
        else { return }
        var builder = RequestBuilder(session: session)
        _ = builder.add(method)
        _ = try? await client.send(builder)
    }
}

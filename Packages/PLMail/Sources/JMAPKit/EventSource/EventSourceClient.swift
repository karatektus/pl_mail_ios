import Foundation
import OSLog

/// A JMAP `StateChange` pushed over EventSource.
///
/// Deliberately tiny: JMAP never pushes mail, only the news that a state token
/// moved. The recipient then calls `/changes` to find out what.
public struct StateChange: Hashable, Sendable, Decodable {
    /// New state tokens by account id, then by object type.
    public var changed: [String: [String: String]]

    private enum CodingKeys: String, CodingKey {
        case changed
    }
}

/// Listens for state changes while the app is in front.
///
/// **This must never be held in the background.** Each connection occupies a
/// FrankenPHP worker for its entire life, and on a home NAS the pool is small —
/// N connected clients means N workers gone, and once they are all taken the
/// server stops answering ordinary requests, including the web UI. The server
/// hard-closes every connection at 300 seconds and expects a reconnect;
/// background delivery is Web Push's job, not this.
public actor EventSourceClient {
    /// The server closes cleanly at 300s. Treated as success, not an error:
    /// backing off after an expected close would make the stream progressively
    /// less live for no reason.
    static let expectedLifetime: Duration = .seconds(300)

    private let client: JMAPClient
    private let credential: Credential
    private let logger = Logger(subsystem: "de.plmail", category: "sse")

    private var task: Task<Void, Never>?
    private var reservation: RequestGate.Reservation?

    public init(client: JMAPClient, credential: Credential) {
        self.client = client
        self.credential = credential
    }

    public var isRunning: Bool { task != nil }

    /// Whether a stream is open **right now**, as opposed to a reconnect loop
    /// existing. Kept here as well as reported so a caller that arrives late
    /// can ask rather than wait for the next transition.
    public private(set) var isConnected = false

    /// Opens the stream, reconnecting until stopped.
    ///
    /// - Parameters:
    ///   - onChange: Called for every state change, including the one the
    ///     server sends immediately on connect — which is why no separate
    ///     "catch up on connect" request is needed.
    ///   - onConnection: Called with `true` the moment the server answers 200
    ///     and with `false` whenever the connection ends, including between
    ///     reconnect attempts. **This is the only honest answer to "is the app
    ///     live?"** — `isRunning` says a task exists, which stays true through
    ///     a five-minute backoff against a server that is refusing.
    public func start(
        onChange: @escaping @Sendable (StateChange) async -> Void,
        onConnection: @escaping @Sendable (Bool) async -> Void = { _ in }
    ) {
        guard task == nil else { return }

        // Held for the connection's life. SSE takes no JMAP slot in the
        // protocol's model, but it does take the resource that actually runs
        // out, so the request gate is narrowed to match.
        task = Task { [weak self] in
            await self?.reserveSlot()

            var attempt = 0

            while Task.isCancelled == false {
                let opened = Date.now

                do {
                    try await self?.listen(onChange: onChange, onConnection: onConnection)

                    // A clean close at roughly the expected lifetime is the
                    // server doing what it said it would.
                    let lived = Date.now.timeIntervalSince(opened)
                    attempt = lived >= 240 ? 0 : attempt + 1
                } catch {
                    attempt += 1
                    if Task.isCancelled == false { await self?.log(error) }
                }

                // Stopped: ``stop()`` has said so already, and by now another
                // stream may be open that a late "gone" would be about.
                guard Task.isCancelled == false else { return }

                // Down between attempts, whichever way the last one ended. A
                // dot that stayed green through a backoff would be green
                // exactly when somebody is trying to find out why nothing is
                // arriving.
                await self?.setConnected(false)
                await onConnection(false)

                if attempt > 0 {
                    // Only a *short* connection means something is wrong.
                    let backoff = min(pow(2, Double(attempt)), 300)
                    try? await Task.sleep(for: .seconds(backoff * Double.random(in: 0.5...1)))
                }
            }
        }
    }

    /// Closes the stream.
    ///
    /// Called the moment the app stops being frontmost. The worker this holds
    /// is not the app's to keep.
    public func stop() {
        task?.cancel()
        task = nil
        isConnected = false

        let held = reservation
        reservation = nil

        Task { await held?.end() }
    }

    // MARK: - Connection

    private func listen(
        onChange: @escaping @Sendable (StateChange) async -> Void,
        onConnection: @escaping @Sendable (Bool) async -> Void
    ) async throws {
        let session = try await client.session()

        guard
            let url = session.eventSourceURL.expanded([
                "types": "Email,Thread,Mailbox",
                "closeafter": "no",
                "ping": "30",
            ])
        else { return }

        var request = URLRequest(url: url)
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue(credential.authorizationHeader, forHTTPHeaderField: "Authorization")
        // Longer than the server's own 300s close, so the timeout never fires
        // before the close this expects.
        request.timeoutInterval = 360

        let (stream, response) = try await URLSession.shared.bytes(for: request)

        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw JMAPError.unexpectedStatus(
                code: (response as? HTTPURLResponse)?.statusCode ?? -1)
        }

        setConnected(true)
        await onConnection(true)

        var parser = EventStreamParser()

        for try await byte in stream {
            // `ping` events and comments need no handling: their only job is
            // to keep the connection from being reaped by an intermediary.
            guard let event = parser.take(byte), event.name == "state" else { continue }

            try Task.checkCancellation()

            if let change = Self.decode(event.data) { await onChange(change) }
        }
    }

    private func setConnected(_ connected: Bool) {
        isConnected = connected
    }

    private static func decode(_ data: String) -> StateChange? {
        guard data.isEmpty == false else { return nil }

        return try? JSONDecoder().decode(StateChange.self, from: Data(data.utf8))
    }

    private func reserveSlot() async {
        let taken = await client.reservePermit()

        // Stopped while waiting for it: nobody is left to give it back.
        guard Task.isCancelled == false else {
            await taken?.end()
            return
        }

        reservation = taken
    }

    private func log(_ error: any Error) {
        logger.error("Stream ended: \(error, privacy: .public)")
    }
}

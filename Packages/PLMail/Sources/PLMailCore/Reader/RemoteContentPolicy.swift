import Foundation

/// Which senders may load remote images.
///
/// A decision, not a cache. It records something the user chose that the
/// server does not know and cannot re-derive, so it belongs in `UserDefaults`
/// rather than the SwiftData store — whose standing rule is that everything in
/// it is reconstructible from the server and may be deleted on any migration
/// failure. Losing this on a schema change would silently re-block senders the
/// user had already trusted.
///
/// It was previously view state on the reader, which meant it survived neither
/// a relaunch nor a walk back to the list: allow images, go back, return, and
/// they were blocked again.
///
/// Trust is per sender address rather than per message, because "load images
/// from this newsletter" is the actual intent, and per-message would ask again
/// on every issue.
public struct RemoteContentPolicy {
    private static let key = "de.plmail.remoteImageSenders"

    /// `nonisolated(unsafe)` because `UserDefaults` is not `Sendable` but is
    /// documented as thread-safe, and this type is a thin wrapper over it. The
    /// alternative — an actor — would make reading a sender's trust an `await`
    /// inside a view body, for a lookup that is a dictionary hit.
    private nonisolated(unsafe) let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func isAllowed(sender: String?) -> Bool {
        if defaults.bool(forKey: Self.alwaysKey) { return true }
        guard let sender = Self.normalise(sender) else { return false }

        return allowed().contains { Self.entry($0, matches: sender) }
    }

    private static let alwaysKey = "de.plmail.alwaysShowImages"

    /// The server's switch to load every message's images.
    public func setAlwaysShowImages(_ on: Bool) {
        defaults.set(on, forKey: Self.alwaysKey)
    }

    /// The server's list, in place of what is here.
    public func replace(with entries: [String]) {
        let normalised = entries.compactMap(Self.normalise)
        defaults.set(Array(Set(normalised)).sorted(), forKey: Self.key)
    }

    /// An address, `*@domain`, or a pattern with `*` in the local part
    /// (everything else literal), as the server's list holds them.
    static func entry(_ entry: String, matches sender: String) -> Bool {
        guard entry.contains("*") else { return entry == sender }
        guard let at = entry.lastIndex(of: "@"), let senderAt = sender.lastIndex(of: "@") else {
            return false
        }
        guard entry[at...] == sender[senderAt...] else { return false }

        let pattern = entry[..<at].split(separator: "*", omittingEmptySubsequences: false).map(
            String.init)
        var local = Substring(sender[..<senderAt])
        guard let first = pattern.first, local.hasPrefix(first) else { return false }
        local = local.dropFirst(first.count)
        for (index, piece) in pattern.dropFirst().enumerated() {
            let isLast = index == pattern.count - 2
            if isLast { return local.hasSuffix(piece) && local.count >= piece.count }
            guard let range = local.range(of: piece) else { return false }
            local = local[range.upperBound...]
        }
        return local.isEmpty
    }

    public func allow(sender: String?) {
        guard let sender = Self.normalise(sender) else { return }

        var senders = allowed()
        senders.insert(sender)
        defaults.set(Array(senders).sorted(), forKey: Self.key)
    }

    public func revoke(sender: String?) {
        guard let sender = Self.normalise(sender) else { return }

        var senders = allowed()
        senders = senders.filter { $0 != sender && Self.entry($0, matches: sender) == false }
        defaults.set(Array(senders).sorted(), forKey: Self.key)
    }

    /// Everything trusted, for a settings screen to show and undo.
    public func allowedSenders() -> [String] {
        allowed().sorted()
    }

    public func revokeAll() {
        defaults.removeObject(forKey: Self.key)
    }

    private func allowed() -> Set<String> {
        Set(defaults.stringArray(forKey: Self.key) ?? [])
    }

    /// Case-folded, because addresses are compared not displayed here, and a
    /// sender who varies their capitalisation is still the same sender.
    private static func normalise(_ sender: String?) -> String? {
        guard let sender else { return nil }

        let trimmed = sender.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        return trimmed.isEmpty ? nil : trimmed
    }
}

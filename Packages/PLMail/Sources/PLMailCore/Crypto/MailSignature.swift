/// The server's word on a signature it can read: signed mail that is not
/// encrypted is checked there, against the keys and certificates it holds.
public struct MailSignature: Sendable, Hashable {
    public enum State: String, Sendable, Hashable {
        case valid
        /// Intact, and nothing confirms who signed it.
        case untrusted
        /// Changed on the way, or not the sender's.
        case invalid
        case unknownKey = "unknown_key"
        /// Not the key plMail knows for the sender.
        case keyChanged = "key_changed"
        /// Not checked yet. Also for a word this app does not know: saying
        /// nothing is certain is better than guessing.
        case pending
    }

    public var state: State
    /// A fingerprint in groups of four, as people compare them aloud, or the
    /// signer's address. Nil until the server has checked.
    public var signer: String?

    public init(state: String?, signer: String?) {
        self.state = state.flatMap(State.init(rawValue:)) ?? .pending
        guard self.state != .pending, let signer, signer.isEmpty == false else { return }
        self.signer =
            signer.allSatisfy { $0.isHexDigit && $0.isUppercase == false }
            ? Self.grouped(signer) : signer
    }

    private static func grouped(_ fingerprint: String) -> String {
        let characters = Array(fingerprint.uppercased())
        return stride(from: 0, to: characters.count, by: 4)
            .map { String(characters[$0..<min($0 + 4, characters.count)]) }
            .joined(separator: " ")
    }
}

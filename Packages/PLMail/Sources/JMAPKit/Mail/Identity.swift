/// An RFC 8621 `Identity` — a sendable address for one account.
///
/// Comes from the same list the web composer's From dropdown shows: the
/// account's sendable aliases, primary first. An account with no alias rows
/// yields one synthetic identity for the account address itself, so the list
/// is never empty.
public struct Identity: Hashable, Sendable, Codable {
    public var id: IdentityID
    public var name: String?
    public var email: String?
    public var replyTo: [EmailAddress]?
    public var bcc: [EmailAddress]?
    /// Whether `bcc` is the account's list rather than one of the address's
    /// own (pl_mail#931): an empty list alone could be either "the account has
    /// none" or "this address deliberately none". Nil is a server that cannot
    /// say, and that refuses `bcc` in an `Identity/set`.
    public var bccInherited: Bool?
    /// The same for `replyTo` (pl_mail#1237). Nil is also a server that
    /// refuses a draft's `replyTo`, and with it the whole save.
    public var replyToInherited: Bool?
    public var textSignature: String?
    public var htmlSignature: String?
    /// What a reply from this identity signs with (pl_mail#695); the same as
    /// the two above unless the account has a signature for replies of its
    /// own. Empty is "replies sign with nothing"; nil is a server that does
    /// not know the difference.
    public var replyTextSignature: String?
    public var replyHtmlSignature: String?
    public var mayDelete: Bool?

    public init(id: IdentityID) {
        self.id = id
    }
}

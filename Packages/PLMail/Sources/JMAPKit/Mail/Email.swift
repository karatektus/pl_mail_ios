/// An RFC 8621 `Email`, as plMail publishes it.
///
/// Every property is optional because `Email/get` honours a `properties`
/// filter and returns only what was asked for — a partial Email is the normal
/// case, not an error. `id` is the exception: the server returns it regardless
/// of the requested property set.
public struct Email: Hashable, Sendable, Codable {
    public var id: EmailID
    public var blobID: BlobID?
    public var threadID: ThreadID?

    /// Which mailboxes this message is in, in the **Mailbox (binding)** id
    /// space — the same ids `inMailbox` and `Email/set` take.
    ///
    /// Derived from the per-message label join, not the thread-level union:
    /// the latter would report a mailbox for every message in the thread.
    public var mailboxIDs: JMAPIDSet<MailboxID>?

    public var keywords: KeywordSet?
    public var size: Int?

    /// When the message arrived. The server falls back through
    /// `receivedAt ?? sentAt ?? createdAt`, so in practice it is always
    /// present — but it is typed nullable, and any sort must order nils last
    /// rather than assume.
    public var receivedAt: UTCDate?
    public var sentAt: UTCDate?

    /// Header ids with the angle brackets already stripped.
    public var messageID: [String]?
    public var inReplyTo: [String]?
    public var references: [String]?

    public var subject: String?

    /// Address lists are `null` rather than `[]` when empty — the mapper
    /// returns nil for an empty list, so an absent `to` is normal.
    public var from: [EmailAddress]?
    public var sender: [EmailAddress]?
    public var to: [EmailAddress]?
    public var cc: [EmailAddress]?
    public var bcc: [EmailAddress]?
    public var replyTo: [EmailAddress]?

    public var hasAttachment: Bool?

    /// Plain text, whitespace-collapsed, capped at 256 characters.
    public var preview: String?

    /// `pgp_encrypted`, `pgp_signed`, `smime_encrypted`… for end-to-end
    /// encrypted or signed mail (pl_mail#28); nil for ordinary mail. The body
    /// of an encrypted one is empty: the device opens the raw message.
    public var cryptoType: String?
    /// What the server found when it checked a signed message: `valid`,
    /// `untrusted`, `invalid`, `unknown_key`, `key_changed`, or nil while it
    /// has not looked yet.
    public var signatureState: String?
    /// Who signed: a fingerprint in hex, or an address.
    public var signer: String?
    /// Whether an encrypted message's text is on the server after all, as an
    /// account that keeps decrypted mail has it. Never null from a server that
    /// was asked, so nil means the crypto properties were not asked for.
    public var decryptedOnServer: Bool?
    /// The picture the web shows beside the sender, as a path on the server
    /// (plMail extension, asked for by name); nil for initials.
    public var senderPicture: String?

    /// The emoji, when this email is itself a Gmail reaction (pl_mail#1151);
    /// nil for any other mail. This and the three below are plMail extensions
    /// sent only when asked for by name.
    public var reaction: String?
    /// The email this reaction is drawn on, when that email is in its
    /// conversation. The reader then hides this one, as the web does.
    public var reactionTo: EmailID?
    /// The reactions to this email, one per emoji, in first-used order.
    public var reactions: [ReactionChip]?
    /// Whether to offer reacting here. The server's whole answer — the
    /// person's setting, the mailbox's send right and Gmail's limits — so the
    /// app adds no rule of its own.
    public var canReact: Bool?
    /// Whom Reply all copies in (pl_mail#1251), the server's whole answer:
    /// empty when it would add nobody, nil from a server that does not say.
    public var replyAllCc: [EmailAddress]?
    /// Who answers this mail: the identity it was sent to, or for a draft the
    /// one it is written from. The only place a catch-all address is named,
    /// since `Identity/get` cannot list them. Nil stays on the primary.
    public var replyFrom: Identity?

    /// Which of a shared mailbox's people wrote it. Nil for mail that came
    /// in, and unless asked for by name.
    public var writers: EmailWriters?

    public var textBody: [BodyPart]?
    public var htmlBody: [BodyPart]?
    public var attachments: [BodyPart]?

    /// Keyed by `partId`. Only populated when the request asked for it.
    public var bodyValues: [String: BodyValue]?

    public init(id: EmailID) {
        self.id = id
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case blobID = "blobId"
        case threadID = "threadId"
        case mailboxIDs = "mailboxIds"
        case keywords, size, receivedAt, sentAt
        case messageID = "messageId"
        case inReplyTo, references, subject
        case from, sender, to, cc, bcc, replyTo
        case signatureState, signer, decryptedOnServer
        case hasAttachment, preview, cryptoType, senderPicture, textBody, htmlBody, attachments,
            bodyValues, reaction, reactionTo, reactions, canReact, replyAllCc,
            replyFrom, writers
    }
}

/// Who wrote a message in plMail, by user id, as the mailbox's members see it.
public struct EmailWriters: Hashable, Sendable, Codable {
    /// Who began the draft.
    public var startedBy: String?
    /// Who saved or sent it last.
    public var sentBy: String?
    /// Whether it went out in the mailbox's name with the writer in `Sender`.
    public var onBehalf: Bool

    public init(startedBy: String? = nil, sentBy: String? = nil, onBehalf: Bool = false) {
        self.startedBy = startedBy
        self.sentBy = sentBy
        self.onBehalf = onBehalf
    }

    private enum CodingKeys: String, CodingKey { case startedBy, sentBy, onBehalf }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        startedBy = try? c.decodeIfPresent(String.self, forKey: .startedBy)
        sentBy = try? c.decodeIfPresent(String.self, forKey: .sentBy)
        onBehalf = (try? c.decodeIfPresent(Bool.self, forKey: .onBehalf)) ?? false
    }
}

/// One emoji under a message (pl_mail#1151): the others who chose it, by
/// display name, and whether the user did.
public struct ReactionChip: Hashable, Sendable, Codable {
    public var emoji: String
    public var count: Int
    public var people: [String]
    public var mine: Bool

    public init(emoji: String, count: Int, people: [String] = [], mine: Bool = false) {
        self.emoji = emoji
        self.count = count
        self.people = people
        self.mine = mine
    }

    private enum CodingKeys: String, CodingKey { case emoji, count, people, mine }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        emoji = try c.decode(String.self, forKey: .emoji)
        count = (try? c.decodeIfPresent(Int.self, forKey: .count)) ?? 0
        people = (try? c.decodeIfPresent([String].self, forKey: .people)) ?? []
        mine = (try? c.decodeIfPresent(Bool.self, forKey: .mine)) ?? false
    }
}

extension Email {
    /// The `partId` of the two synthetic body parts plMail publishes.
    ///
    /// plMail stores a flattened body (`bodyText` / `bodyHtmlSafe`) rather than
    /// a MIME tree, so every Email has at most these two parts and they are
    /// stable per message. The spec still says to treat `partId` as opaque, so
    /// these are for reading `bodyValues` after a fetch, not for constructing
    /// requests.
    public enum SyntheticPart {
        public static let text = "text"
        public static let html = "html"
    }

    /// The HTML body, if it was fetched.
    ///
    /// Always the server's sanitised version — the raw column is never
    /// published. Render it on a permanently light background regardless of
    /// the app's theme: mail is authored for white, and a dark surface gives
    /// black text on black.
    public var htmlBodyValue: String? {
        bodyValues?[SyntheticPart.html]?.value
    }

    public var textBodyValue: String? {
        bodyValues?[SyntheticPart.text]?.value
    }
}

/// An RFC 8621 `EmailBodyPart`.
public struct BodyPart: Hashable, Sendable, Codable {
    public var partID: String?
    public var blobID: BlobID?
    public var size: Int?
    public var type: String?
    public var charset: String?
    public var disposition: String?
    public var cid: String?
    public var name: String?

    public init() {}

    /// Inline parts have no filename and are referenced from the HTML body by
    /// `cid:`. They must be served into the renderer from a local cache rather
    /// than by handing the download URL to a web view.
    public var isInline: Bool {
        disposition?.lowercased() == "inline" || cid != nil
    }

    private enum CodingKeys: String, CodingKey {
        case partID = "partId"
        case blobID = "blobId"
        case size, type, charset, disposition, cid, name
    }
}

/// An RFC 8621 `EmailBodyValue`.
public struct BodyValue: Hashable, Sendable, Codable {
    public var value: String
    public var isEncodingProblem: Bool?
    public var isTruncated: Bool?

    public init(value: String, isEncodingProblem: Bool? = nil, isTruncated: Bool? = nil) {
        self.value = value
        self.isEncodingProblem = isEncodingProblem
        self.isTruncated = isTruncated
    }
}

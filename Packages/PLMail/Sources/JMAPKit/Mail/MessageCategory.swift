/// The classifier's verdict on a conversation — plMail's answer to Gmail's
/// inbox tabs.
///
/// Read from `Thread.category`, never from `Email.category`: a newsletter
/// somebody replied to has messages in two categories, so a tab drawn from the
/// per-message column would put one conversation under two headings. The
/// resolved conversation value is most-recent-wins and the server computes it.
///
/// **`nil` is not Primary.** A conversation the classifier never saw — mail
/// predating it, a locally-composed draft — matches no tab at all, which is
/// what the web UI does. Folding it into Primary would put mail on the phone's
/// Primary tab that the browser's does not have, and the two would then
/// disagree about the same mailbox.
///
/// **An open set since pl_mail#1124.** The values are the server's tab keys:
/// the five built-in categories, and `c` and a number for a tab the user made.
/// A server with `urn:plmail:params:jmap:inboxtabs` sends `Thread.inboxTab`,
/// which is what the web shows (a switched-off category reads as Primary),
/// and that is what is kept; a server without it sends only the five. Any
/// other token decodes as nil, "no tab", rather than as a value that would
/// fail the query. ``allCases`` is the five built-ins.
public struct MessageCategory: RawRepresentable, Hashable, Sendable, Codable, CaseIterable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let primary = MessageCategory(rawValue: "primary")
    public static let social = MessageCategory(rawValue: "social")
    public static let promotions = MessageCategory(rawValue: "promotions")
    public static let updates = MessageCategory(rawValue: "updates")
    public static let forums = MessageCategory(rawValue: "forums")

    /// The built-in categories, in the web's default order.
    public static let allCases: [MessageCategory] = [
        .primary, .social, .promotions, .updates, .forums,
    ]

    /// One of the five, rather than a tab the user made.
    public var isBuiltIn: Bool { Self.allCases.contains(self) }

    /// Decodes a stored or wire token, treating an unrecognised one as
    /// unclassified. See the note above on why that is not Primary.
    public init?(wire: String?) {
        guard let wire else { return nil }
        let category = MessageCategory(rawValue: wire)
        guard category.isBuiltIn || wire.wholeMatch(of: /c[0-9]+/) != nil else { return nil }

        self = category
    }
}

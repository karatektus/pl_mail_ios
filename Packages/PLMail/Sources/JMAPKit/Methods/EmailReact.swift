/// `Email/react` (pl_mail#1151): the server builds and sends a Gmail reaction
/// to `emailId` — a reply to everybody on it — and stores it before answering.
///
/// The app checks nothing first: `Email/get`'s `canReact` said it may, and a
/// refusal comes back as `forbidden` (with a `reason`) or `invalidArguments`,
/// each with a sentence in its description.
public struct EmailReact: JMAPMethod {
    public static let name = "Email/react"
    public static let capability = Capability.reactions

    public struct Arguments: Encodable, Sendable {
        public var accountID: AccountID
        public var emailID: EmailID
        public var emoji: String

        private enum CodingKeys: String, CodingKey {
            case accountID = "accountId"
            case emailID = "emailId"
            case emoji
        }
    }

    public struct Result: Decodable, Sendable {
        /// The reaction's own email.
        public var emailID: EmailID?
        public var newState: String?

        private enum CodingKeys: String, CodingKey {
            case emailID = "emailId"
            case newState
        }
    }

    public var arguments: Arguments

    public init(accountID: AccountID, emailID: EmailID, emoji: String) {
        arguments = Arguments(accountID: accountID, emailID: emailID, emoji: emoji)
    }
}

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
        /// How many milliseconds Undo may be offered for (pl_mail#1155); nil
        /// from a server that cannot take a reaction back.
        public var undoWindow: Int?
        public var newState: String?

        private enum CodingKeys: String, CodingKey {
            case emailID = "emailId"
            case undoWindow
            case newState
        }
    }

    public var arguments: Arguments

    public init(accountID: AccountID, emailID: EmailID, emoji: String) {
        arguments = Arguments(accountID: accountID, emailID: emailID, emoji: emoji)
    }
}

/// `Email/unreact` (#19, pl_mail#1155): takes back a reaction — `emailId` is
/// the id `Email/react` answered with — while the server still holds it.
/// `cannotUnsend` once it has left.
public struct EmailUnreact: JMAPMethod {
    public static let name = "Email/unreact"
    public static let capability = Capability.reactions

    public struct Arguments: Encodable, Sendable {
        public var accountID: AccountID
        public var emailID: EmailID

        private enum CodingKeys: String, CodingKey {
            case accountID = "accountId"
            case emailID = "emailId"
        }
    }

    public struct Result: Decodable, Sendable {
        public var emailID: EmailID?
        public var newState: String?

        private enum CodingKeys: String, CodingKey {
            case emailID = "emailId"
            case newState
        }
    }

    public var arguments: Arguments

    public init(accountID: AccountID, emailID: EmailID) {
        arguments = Arguments(accountID: accountID, emailID: emailID)
    }
}

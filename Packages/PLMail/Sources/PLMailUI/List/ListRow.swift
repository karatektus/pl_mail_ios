#if os(iOS)

import Foundation
public import PLMailCore

/// One row of a mail list: a conversation, or a single email of one when the
/// user turned conversation view off (pl_mail#615).
///
/// Holds the models rather than copies of their fields, so a row still
/// redraws on its own when its thread or email changes; every property reads
/// through at the place it is used. With an email, what the row shows and
/// what its actions touch is that email alone.
public struct ListRow {
    public let thread: StoredThread
    public let email: StoredEmail?

    public init(thread: StoredThread, email: StoredEmail?) {
        self.thread = thread
        self.email = email
    }

    public var threadID: String { thread.threadID }
    public var accountKey: String { thread.accountKey }
    /// What an action on this row acts on.
    public var emailIDs: [String] { email.map { [$0.emailID] } ?? thread.emailIDs }

    public var subject: String? { email.map(\.subject) ?? thread.subject }
    public var snippet: String { email?.preview ?? thread.snippet }
    /// End-to-end encrypted: subject and preview are not the server's to show.
    public var isEncrypted: Bool {
        MessageSnapshot.isEncrypted(email.map(\.cryptoType) ?? thread.cryptoType)
    }
    /// The sender's picture path, when the server has one.
    public var senderPicture: String? { email.map(\.senderPicture) ?? thread.senderPicture }
    public var participantsSummary: String {
        guard let email else { return thread.participantsSummary }
        return email.fromName ?? email.fromAddress ?? ""
    }
    /// Whose avatar the row draws, so its initials and its colour are one
    /// person's.
    public var latestSender: String {
        guard email == nil else { return participantsSummary }
        return thread.latestSender ?? thread.participantsSummary
    }
    public var participantsAddress: String? {
        email.map(\.fromAddress) ?? thread.participantsAddress
    }
    public var latestReceivedAt: Date { email?.receivedAt ?? thread.latestReceivedAt }
    public var newestEmailID: String? { email?.emailID ?? thread.newestEmailID }
    public var messageCount: Int { email == nil ? thread.messageCount : 1 }

    public var isUnread: Bool { email.map { $0.isSeen == false } ?? thread.isUnread }
    public var isFlagged: Bool { email?.isFlagged ?? thread.isFlagged }
    public var isPinned: Bool { email?.isPinned ?? thread.isPinned }
    public var isDraft: Bool { email?.isDraft ?? thread.isDraft }
    /// Whether an unsent draft is waiting anywhere in what the row stands for.
    public var hasDraft: Bool { email?.isDraft ?? thread.hasDraft }

    /// Whether opening the row means writing on rather than reading.
    ///
    /// A draft on its own is unfinished writing, and so is a reply looked up
    /// in Drafts. Anywhere else a conversation ending in a draft opens as a
    /// conversation: the mail being answered was out of reach otherwise, and
    /// the draft's card has Edit on it.
    public func opensComposer(inDrafts: Bool) -> Bool {
        isDraft && (inDrafts || messageCount == 1)
    }

    public var hasAttachment: Bool { email?.hasAttachment ?? thread.hasAttachment }

    public var isReplied: Bool { email?.isAnswered ?? thread.isReplied }
    /// The files by name, as far as this device knows them.
    public var attachmentNames: [String] {
        (email?.attachmentNames ?? thread.attachmentNames)
            .split(separator: "\n").map(String.init)
    }

    /// Conversation state, whichever row stands for it.
    public var snoozedUntil: Date? { thread.snoozedUntil }
    public var isNew: Bool { thread.isNew }
    public var assigneeID: String? { thread.assigneeID }
    public var category: String? { thread.category }
}

#endif

#if os(iOS)

public import PLMailCore

import Foundation

/// What a list row pushes.
///
/// A value rather than a model object: navigation state outlives the view
/// that created it, and `@Model` types are not `Sendable` and must not
/// leave the actor that owns their context.
public struct ThreadRef: Hashable, Identifiable, Sendable {
    public var threadID: String
    public var accountKey: String
    public var subject: String
    /// The one email the row stood for, when the lists show single emails
    /// (pl_mail#615); nil for a conversation.
    public var emailID: String?

    /// Scoped by account: thread ids are unique only within one.
    public var id: String {
        emailID.map { "\(accountKey)#\(threadID)#\($0)" } ?? "\(accountKey)#\(threadID)"
    }

    init(thread: StoredThread) {
        threadID = thread.threadID
        accountKey = thread.accountKey
        subject = thread.subject.flatMap { $0.isEmpty ? nil : $0 } ?? "(no subject)"
    }

    init(row: ListRow) {
        threadID = row.threadID
        accountKey = row.accountKey
        subject =
            row.isEncrypted && (row.subject == "..." || row.subject?.isEmpty != false)
            ? String(localized: .ui("Encrypted message"))
            : row.subject.flatMap { $0.isEmpty ? nil : $0 } ?? "(no subject)"
        emailID = row.email?.emailID
    }
}

#endif

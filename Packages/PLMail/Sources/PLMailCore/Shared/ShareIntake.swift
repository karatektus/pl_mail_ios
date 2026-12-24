import Foundation

/// Which waiting share is offered to a composer, and when it may go (#41).
@MainActor
public final class ShareIntake {
    public static let shared = ShareIntake(inbox: ShareInbox.appGroup)

    private let inbox: ShareInbox?
    /// The one a composer has, or is being opened for.
    private var offered: SharedMessage.ID?
    /// Declined while something else was being written: back once that is done,
    /// and not each time the app comes to the front.
    private var postponed: Set<SharedMessage.ID> = []

    public init(inbox: ShareInbox?) {
        self.inbox = inbox
    }

    /// Whether anything is waiting, for the sign-in screen to say so.
    public var isWaiting: Bool { inbox?.waiting().isEmpty == false }

    /// The next share to open a composer on, if none is open on one already.
    public func next() -> MailtoRequest? {
        guard offered == nil, let inbox,
            let message = inbox.waiting().first(where: { postponed.contains($0.id) == false })
        else { return nil }
        offered = message.id
        return MailtoRequest(
            subject: message.subject, body: message.text,
            share: .init(
                id: message.id,
                files: message.files.enumerated().map { position, file in
                    .init(
                        name: file.name, type: file.type,
                        url: inbox.file(position, of: message))
                }, unreadable: message.unreadable))
    }

    /// The composer has it on the server, sent it, or threw it away.
    public func finish(_ id: SharedMessage.ID) {
        inbox?.remove(id)
        if offered == id { offered = nil }
    }

    public func postpone(_ id: SharedMessage.ID) {
        postponed.insert(id)
        if offered == id { offered = nil }
    }

    /// Opens a composer on the next share. Only with a mailbox on screen.
    public func offerNext() {
        if let request = next() { IntentRouter.shared.request(mailto: request) }
    }

    /// A composer closed: whatever waited for that may come now, once the
    /// sheet is out of the way.
    public func composerClosed() {
        postponed = []
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            offerNext()
        }
    }

    /// Signing out.
    public func forgetEverything() {
        inbox?.removeAll()
        offered = nil
        postponed = []
    }
}

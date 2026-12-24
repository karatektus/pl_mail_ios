import Foundation
public import JMAPKit
public import Observation

/// "Help me write" while its sheet is open (#25): the task asked for, the
/// instructions for this attempt and where the answer stands.
///
/// Nothing of it is in the message until the writer says so: a model's
/// paragraph that slid into a draft unnoticed is one that is sent unread.
@MainActor
@Observable
public final class WritingHelp {
    /// What there is to work from, read when a task is asked for: the writer
    /// may have gone on writing since the sheet last looked.
    public struct Material: Equatable, Sendable {
        /// The writer's own words, without signature and quote.
        public var draft: String
        public var subject: String
        public var inReplyToEmailID: String?
        /// The account that message is in, whichever one the reply leaves by.
        public var accountID: AccountID
    }

    public static let reply = "reply"

    public let tasks: [String]
    public private(set) var task: String?
    public private(set) var answer: AssistantAnswer?
    /// This attempt's instructions, starting from the saved ones.
    public var note: String

    @ObservationIgnored private let savedNote: String
    @ObservationIgnored private let assistant: Assistant
    @ObservationIgnored private let material: @MainActor () async -> Material
    @ObservationIgnored private var run: AssistantRun?
    @ObservationIgnored private var attempt = 0

    init(
        offered: AICapability.Writing, assistant: Assistant,
        material: @escaping @MainActor () async -> Material
    ) {
        tasks = offered.tasks
        note = offered.systemPrompt
        savedNote = offered.systemPrompt
        self.assistant = assistant
        self.material = material
    }

    /// A drafted reply goes in beside what is written; every other task
    /// rewrites it and takes its place.
    public var replacesDraft: Bool { task != nil && task != Self.reply }

    /// Whether there is something to put into the message.
    public var hasText: Bool {
        answer?.isRunning == false
            && answer?.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    /// Asks the model for one of the tasks, over what is written now.
    public func ask(for task: String) async {
        run?.stop()
        run = nil
        attempt += 1
        let mine = attempt
        self.task = task
        answer = AssistantAnswer()

        let material = await material()
        guard mine == attempt else { return }

        // The server's own rule, said here rather than as a model call that
        // comes back with nothing: a rewrite needs a draft, a reply a draft
        // or a message to answer.
        guard
            material.draft.isEmpty == false
                || (task == Self.reply && material.inReplyToEmailID != nil)
        else {
            answer = .failed("empty")
            return
        }

        run = assistant.start(
            .writing(
                task: task, draft: material.draft, subject: material.subject,
                inReplyToEmailID: material.inReplyToEmailID,
                // Unchanged, the saved one applies, however it reads by then.
                systemPrompt: note == savedNote ? nil : note),
            accountID: material.accountID
        ) { [weak self] answer in
            self?.answer = answer
        }
    }

    /// Stops the model. What has arrived stays, to be used or thrown away.
    public func stop() {
        attempt += 1
        run?.stop()
        run = nil
        guard var stopped = answer, stopped.isRunning else { return }
        stopped.status = .done
        answer = stopped
        if stopped.text.isEmpty { reset() }
    }

    /// Back to choosing a task, the instructions kept.
    public func reset() {
        run?.stop()
        run = nil
        attempt += 1
        task = nil
        answer = nil
    }
}

extension ComposeModel {
    /// A rewrite that took the writer's words, for as long as it can be taken
    /// back without losing anything written since.
    struct Rewrite: Equatable {
        var before: AttributedString
        var after: String
    }

    /// Whether help with writing is offered for this message. Not while it
    /// will go out encrypted: what is written there is not shown to the
    /// server, and a model is asked by the server.
    public var offersWritingHelp: Bool {
        writingHelp?.tasks.isEmpty == false && encryptionPlan.encrypt == false
    }

    func readWritingHelp(_ offered: AICapability.Writing?) {
        guard writingHelp == nil, let offered else { return }
        writingHelp = WritingHelp(offered: offered, assistant: Assistant(client: client)) {
            [weak self] in
            await self?.writingMaterial()
                ?? .init(draft: "", subject: "", accountID: AccountID(""))
        }
    }

    private func writingMaterial() async -> WritingHelp.Material {
        let answered = await answeredEmailID()
        return WritingHelp.Material(
            draft: MailHTML.plainText(from: ownWords)
                .trimmingCharacters(in: .whitespacesAndNewlines),
            subject: subject, inReplyToEmailID: answered,
            accountID: answered == nil ? accountIDOfComposer : openedInID)
    }

    /// What the user wrote, without the signature the app put under it.
    private var ownWords: AttributedString {
        var words = body
        if let signature = signatureInPlace {
            words.removeSubrange(
                words.characters.index(words.endIndex, offsetBy: -signature.count)..<words.endIndex
            )
        }
        return words
    }

    private var signatureInPlace: String? {
        guard let appendedSignature,
            String(body.characters.suffix(appendedSignature.count)) == appendedSignature
        else { return nil }
        return appendedSignature
    }

    /// Puts the answer into the message: a drafted reply under what is
    /// written, a rewrite in its place, the signature under either.
    public func acceptWritingHelp() {
        guard let help = writingHelp, help.hasText, let answer = help.answer else { return }
        let text = answer.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let before = body
        let signature = signatureInPlace
        var words = ownWords

        if help.replacesDraft {
            words = AttributedString(text)
        } else {
            while words.characters.last?.isWhitespace == true {
                words.removeSubrange(
                    words.characters.index(before: words.endIndex)..<words.endIndex)
            }
            words.append(AttributedString(words.characters.isEmpty ? text : "\n\n" + text))
        }
        if let signature { words.append(AttributedString(signature)) }

        body = words
        rewrite =
            help.replacesDraft ? Rewrite(before: before, after: String(words.characters)) : nil
        help.reset()
    }

    /// Whether the last thing that happened to the text was a rewrite. By its
    /// words: the editor writes attributes of its own into what it is given.
    public var canUndoRewrite: Bool {
        rewrite.map { $0.after == String(body.characters) } ?? false
    }

    /// Puts back the words a rewrite took the place of.
    public func undoRewrite() {
        guard let rewrite, canUndoRewrite else { return }
        body = rewrite.before
        self.rewrite = nil
    }
}

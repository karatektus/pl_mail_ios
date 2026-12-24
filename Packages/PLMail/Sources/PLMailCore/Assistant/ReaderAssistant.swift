import Foundation
public import JMAPKit
public import Observation

/// Summary and translations for one open conversation (#25).
///
/// Beside the loader rather than in it: the messages are read again whenever
/// something arrives, and an answer the model spent a minute on must not be
/// one of the things that forgets.
@MainActor
@Observable
public final class ReaderAssistant {
    public private(set) var capability: AICapability?
    public private(set) var summary: AssistantAnswer?
    /// Whether the summary being written reads the whole of a long
    /// conversation, which takes minutes.
    public private(set) var isReadingAll = false
    private var translations: [String: AssistantAnswer] = [:]
    private var translated: Set<String> = []

    @ObservationIgnored private let assistant: Assistant
    @ObservationIgnored private let threadID: String
    @ObservationIgnored private let accountID: AccountID
    /// The app's own language, for where the person has not chosen one.
    @ObservationIgnored private let language: String
    @ObservationIgnored private var summarising: AssistantRun?
    @ObservationIgnored private var translating: [String: AssistantRun] = [:]

    public init(
        assistant: Assistant, threadID: String, accountID: AccountID, language: String
    ) {
        self.assistant = assistant
        self.threadID = threadID
        self.accountID = accountID
        self.language = language
    }

    // MARK: - Summary

    /// Whether a summary of this many messages is offered. Drafts are not to
    /// be counted: the server leaves them out of what the model reads and
    /// refuses a message and a draft as too short.
    public func offersSummary(ofMessages count: Int) -> Bool {
        capability?.summary.map { count >= $0.minMessages } ?? false
    }

    /// Reads what may be asked for, and shows the summary the server has kept.
    /// Asking for a kept one costs no model call, and says whether the
    /// conversation has moved on since.
    ///
    /// - Parameter count: The conversation's messages, drafts left out.
    public func open(messages count: Int) async {
        capability = await assistant.capability()
        guard offersSummary(ofMessages: count), summarising == nil else { return }

        let run = assistant.start(
            .summary(threadID: threadID, full: false), accountID: accountID, onlyStored: true
        ) { [weak self] answer in
            // Nothing kept is the ordinary case, and one asked for meanwhile
            // is newer than what was.
            guard let self, answer.status == .done, summarising == nil else { return }
            summary = answer
        }
        await run.finish()
    }

    /// Asks for a summary.
    ///
    /// - Parameter all: Read the whole of a long conversation.
    public func summarise(all: Bool = false) {
        summarising?.leave()
        isReadingAll = all
        summary = AssistantAnswer()
        summarising = assistant.start(
            .summary(threadID: threadID, full: all), accountID: accountID
        ) { [weak self] answer in
            self?.summary = answer
            if answer.isRunning == false { self?.summarising = nil }
        }
    }

    /// Stops the summary being written. Nothing of it is kept.
    public func stopSummary() {
        summarising?.stop()
        summarising = nil
        summary = nil
    }

    // MARK: - Translation

    /// The language a message is translated into.
    public var targetLanguage: String { capability?.translation?.language ?? language }

    public func translation(of emailID: String) -> AssistantAnswer? { translations[emailID] }

    /// Whether a message's translation is on screen in place of the message.
    public func isTranslated(_ emailID: String) -> Bool { translated.contains(emailID) }

    /// Shows a message's translation, asking for it the first time and after
    /// a failure.
    public func translate(_ emailID: String) {
        translated.insert(emailID)
        if let existing = translations[emailID], existing.status != .failed { return }

        translations[emailID] = AssistantAnswer()
        translating[emailID] = assistant.start(
            .translation(emailID: emailID, language: language), accountID: accountID
        ) { [weak self] answer in
            self?.translations[emailID] = answer
            if answer.isRunning == false { self?.translating[emailID] = nil }
        }
    }

    /// Back to the message as it was sent; the translation stays at hand.
    public func showOriginal(_ emailID: String) {
        translated.remove(emailID)
    }

    /// The conversation was closed: the server finishes what it was asked for
    /// and keeps it, but nobody here is waiting.
    public func leave() {
        summarising?.leave()
        translating.values.forEach { $0.leave() }
        if summary?.isRunning == true { summary = nil }
        for (id, answer) in translations where answer.isRunning {
            translations[id] = nil
            translated.remove(id)
        }
        summarising = nil
        translating = [:]
    }
}

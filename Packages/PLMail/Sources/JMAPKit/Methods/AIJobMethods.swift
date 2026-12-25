import Foundation

/// What the assistant may do for this person (`urn:plmail:params:jmap:ai`,
/// pl_mail#946). A feature switched off, by the installation or by the person,
/// is absent; an unknown one is ignored.
public struct AICapability: Hashable, Sendable, Decodable {
    public struct Writing: Hashable, Sendable, Decodable {
        public var tasks: [String]
        /// The person's own standing instruction, to start the editable one from.
        public var systemPrompt: String

        public init(tasks: [String], systemPrompt: String = "") {
            self.tasks = tasks
            self.systemPrompt = systemPrompt
        }

        private enum CodingKeys: String, CodingKey { case tasks, systemPrompt }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            tasks = (try? c.decodeIfPresent([String].self, forKey: .tasks)) ?? []
            systemPrompt = (try? c.decodeIfPresent(String.self, forKey: .systemPrompt)) ?? ""
        }
    }

    public struct Summary: Hashable, Sendable, Decodable {
        /// From how many messages, drafts left out, a summary is worth asking for.
        public var minMessages: Int

        public init(minMessages: Int = 2) {
            self.minMessages = minMessages
        }

        private enum CodingKeys: String, CodingKey { case minMessages }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            minMessages = (try? c.decodeIfPresent(Int.self, forKey: .minMessages)) ?? 2
        }
    }

    public struct Translation: Hashable, Sendable, Decodable {
        /// The language the person chose, or nil for the app's own.
        public var language: String?

        public init(language: String? = nil) {
            self.language = language
        }
    }

    public var writing: Writing?
    public var summary: Summary?
    public var translation: Translation?

    public init(
        writing: Writing? = nil, summary: Summary? = nil, translation: Translation? = nil
    ) {
        self.writing = writing
        self.summary = summary
        self.translation = translation
    }

    private enum CodingKeys: String, CodingKey { case features }
    private enum Feature: String, CodingKey { case writing, summary, translation }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // PHP writes an empty map as `[]`, which is no container of features.
        guard let features = try? c.nestedContainer(keyedBy: Feature.self, forKey: .features)
        else { return }
        writing = try? features.decodeIfPresent(Writing.self, forKey: .writing)
        summary = try? features.decodeIfPresent(Summary.self, forKey: .summary)
        translation = try? features.decodeIfPresent(Translation.self, forKey: .translation)
    }
}

/// One request to the model the server was set up with. The server makes the
/// call and keeps the host, the model and any key; the app asks how far it got.
public struct AIJob: Hashable, Sendable, Decodable {
    public enum Status: String, Hashable, Sendable {
        /// The model is loading, or reading what it was given.
        case waiting
        case generating
        case done
        case failed
    }

    /// The feature's answer. Every property is one feature's or another's.
    public struct Answer: Hashable, Sendable, Decodable {
        public var text: String?
        /// False once what it was written from has changed.
        public var fresh: Bool?
        /// Written from a part of something too long to send whole.
        public var partial: Bool?
        /// A summary written from the whole of a long conversation.
        public var full: Bool?
        /// The source language's name, in the language asked for.
        public var fromLabel: String?
        public var alreadyInTarget: Bool?
        public var leavesOutQuote: Bool?
    }

    public var id: String
    public var status: Status
    /// What the model has written so far.
    public var text: String
    public var result: Answer?
    /// A kind such as `timeout`, `unreachable` or `notStored`, when failed.
    public var error: String?

    private enum CodingKeys: String, CodingKey { case id, status, text, result, error }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        // A status this app has not heard of is a job still going: it is asked
        // about again rather than given up on.
        status =
            Status(rawValue: (try? c.decodeIfPresent(String.self, forKey: .status)) ?? "")
            ?? .waiting
        text = (try? c.decodeIfPresent(String.self, forKey: .text)) ?? ""
        result = try? c.decodeIfPresent(Answer.self, forKey: .result)
        error = try? c.decodeIfPresent(String.self, forKey: .error)
    }
}

/// What a feature is asked about; the ids are the account's.
public enum AIJobInput: Hashable, Sendable {
    case summary(threadID: String, full: Bool)
    /// `language` is the app's own, for where the person has not chosen one.
    case translation(emailID: String, language: String)
    /// A nil `systemPrompt` keeps the person's saved instruction; an empty one
    /// sets it aside for this attempt.
    case writing(
        task: String, draft: String, subject: String, inReplyToEmailID: String?,
        systemPrompt: String?)
}

/// `AIJob/set`: starts a job, or stops one so that nothing of it is kept.
public struct AIJobSet: JMAPMethod {
    public static let name = "AiJob/set"
    public static let capability = Capability.ai
    static let creationID = "job"

    public struct Create: Encodable, Sendable {
        var input: AIJobInput
        var onlyStored: Bool

        private enum CodingKeys: String, CodingKey { case feature, input, onlyStored }
        private enum Input: String, CodingKey {
            case threadId, full, emailId, language, task, draft, subject, inReplyToEmailId
            case systemPrompt
        }

        public func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            if onlyStored { try c.encode(true, forKey: .onlyStored) }
            var i = c.nestedContainer(keyedBy: Input.self, forKey: .input)

            switch input {
            case .summary(let threadID, let full):
                try c.encode("summary", forKey: .feature)
                try i.encode(threadID, forKey: .threadId)
                try i.encode(full, forKey: .full)
            case .translation(let emailID, let language):
                try c.encode("translation", forKey: .feature)
                try i.encode(emailID, forKey: .emailId)
                try i.encode(language, forKey: .language)
            case .writing(let task, let draft, let subject, let inReplyTo, let prompt):
                try c.encode("writing", forKey: .feature)
                try i.encode(task, forKey: .task)
                try i.encode(draft, forKey: .draft)
                try i.encode(subject, forKey: .subject)
                try i.encodeIfPresent(inReplyTo, forKey: .inReplyToEmailId)
                try i.encodeIfPresent(prompt, forKey: .systemPrompt)
            }
        }
    }

    public struct Arguments: Encodable, Sendable {
        var accountId: AccountID
        var create: [String: Create]?
        var destroy: [String]?
    }

    public struct Refusal: Decodable, Sendable, Hashable {
        public var type: String
        /// plMail's word for it: `tooShort`, `empty`, `encrypted`, …
        public var reason: String?
    }

    public struct Result: Decodable, Sendable {
        private var created: [String: AIJob]?
        private var notCreated: [String: Refusal]?

        public var job: AIJob? { created?[creationID] }
        public var refusal: Refusal? { notCreated?[creationID] }
    }

    public var arguments: Arguments

    /// Starts a job. With `onlyStored` the model is never asked: the answer is
    /// what the server has kept, or a failure saying it has nothing.
    public init(accountID: AccountID, input: AIJobInput, onlyStored: Bool = false) {
        arguments = Arguments(
            accountId: accountID,
            create: [Self.creationID: Create(input: input, onlyStored: onlyStored)])
    }

    public init(accountID: AccountID, stopping id: String) {
        arguments = Arguments(accountId: accountID, destroy: [id])
    }
}

public struct AIJobGet: JMAPMethod {
    public static let name = "AiJob/get"
    public static let capability = Capability.ai

    public struct Arguments: Encodable, Sendable {
        var accountId: AccountID
        var ids: [String]
    }

    public struct Result: Decodable, Sendable {
        public var list: [AIJob]
    }

    public var arguments: Arguments

    public init(accountID: AccountID, id: String) {
        arguments = Arguments(accountId: accountID, ids: [id])
    }
}

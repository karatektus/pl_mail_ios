import Foundation
public import JMAPKit

/// Where one request to the model stands, as a screen draws it.
public struct AssistantAnswer: Equatable, Sendable {
    public var status: AIJob.Status
    /// What was written so far, and in the end the whole of it.
    public var text: String
    public var details: AIJob.Answer?
    /// Why there is no answer: the server's word for it.
    public var failure: String?

    public init(
        status: AIJob.Status = .waiting, text: String = "", details: AIJob.Answer? = nil,
        failure: String? = nil
    ) {
        self.status = status
        self.text = text
        self.details = details
        self.failure = failure
    }

    init(_ job: AIJob) {
        self.init(
            status: job.status, text: job.result?.text ?? job.text, details: job.result,
            failure: job.error)
    }

    static func failed(_ kind: String) -> Self { Self(status: .failed, failure: kind) }

    public var isRunning: Bool { status == .waiting || status == .generating }
    /// Nothing written yet, which can last half a minute while a model loads.
    public var isWaiting: Bool { isRunning && text.isEmpty }
    /// What it was written from has changed since.
    public var isStale: Bool { details?.fresh == false }
    public var isPartial: Bool { details?.partial == true }
    public var isWhole: Bool { details?.full == true }
}

/// The server's assistant, asked from the phone (#25, pl_mail#946).
///
/// The server asks the model, never the phone: the app names a feature and
/// what it is about. A model may be silent for half a minute and a phone holds
/// a connection badly, so a job is started and then asked about.
@MainActor
public final class Assistant {
    /// How many times in a row the server may be out of reach before a job is
    /// given up on. One lost request must not cost a minute's writing.
    static let patience = 5

    private let client: JMAPClient
    private let interval: Duration

    public init(client: JMAPClient, interval: Duration = .seconds(1)) {
        self.client = client
        self.interval = interval
    }

    /// What this person may ask for; nil where there is no assistant.
    public func capability() async -> AICapability? {
        try? await client.session().capabilities.ai
    }

    /// Starts a job and reports every state of it until it is finished,
    /// stopped or left.
    ///
    /// - Parameters:
    ///   - input: The feature and what it is about.
    ///   - accountID: The account the ids in it belong to.
    ///   - onlyStored: Never ask the model, only for what the server has kept.
    ///   - publish: Told each state, the last one included.
    /// - Returns: The running job.
    public func start(
        _ input: AIJobInput, accountID: AccountID, onlyStored: Bool = false,
        publish: @escaping @MainActor (AssistantAnswer) -> Void
    ) -> AssistantRun {
        AssistantRun(
            client: client, interval: interval, accountID: accountID,
            call: AIJobSet(accountID: accountID, input: input, onlyStored: onlyStored),
            publish: publish)
    }
}

/// One job being followed.
@MainActor
public final class AssistantRun {
    private let client: JMAPClient
    private let interval: Duration
    private let accountID: AccountID
    private var publish: (@MainActor (AssistantAnswer) -> Void)?
    private var jobID: String?
    private var isStopped = false
    private var following: Task<Void, Never>?

    fileprivate init(
        client: JMAPClient, interval: Duration, accountID: AccountID, call: AIJobSet,
        publish: @escaping @MainActor (AssistantAnswer) -> Void
    ) {
        self.client = client
        self.interval = interval
        self.accountID = accountID
        self.publish = publish
        following = Task { await self.follow(call) }
    }

    /// Waits until there is nothing more to hear.
    public func finish() async {
        await following?.value
    }

    /// Stops listening. The server finishes, and keeps a summary or a
    /// translation for the next time it is asked for.
    public func leave() {
        publish = nil
    }

    /// Stops the model, and nothing of what it wrote is kept.
    public func stop() {
        publish = nil
        guard isStopped == false else { return }
        isStopped = true
        // Before the server has named the job there is nothing to stop by:
        // ``follow(_:)`` does it as soon as it hears the name.
        if let jobID { drop(jobID) }
    }

    private func drop(_ id: String) {
        // Its own task: the screen that stopped it may be gone already.
        Task { [client, accountID] in
            guard let session = try? await client.session() else { return }
            var builder = RequestBuilder(session: session)
            _ = builder.add(AIJobSet(accountID: accountID, stopping: id))
            _ = try? await client.send(builder)
        }
    }

    private func follow(_ call: AIJobSet) async {
        var job: AIJob
        do {
            var builder = RequestBuilder(session: try await client.session())
            let set = builder.add(call)
            let result = try await client.send(builder).result(of: set)
            guard let started = result.job else {
                let refusal = result.refusal
                publish?(.failed(refusal?.reason ?? refusal?.type ?? "serverFail"))
                return
            }
            job = started
        } catch {
            publish?(.failed("offline"))
            return
        }

        jobID = job.id
        if isStopped {
            if job.isFinished == false { drop(job.id) }
            return
        }
        publish?(AssistantAnswer(job))

        var misses = 0
        while job.isFinished == false {
            try? await Task.sleep(for: interval)
            guard publish != nil else { return }

            do {
                var builder = RequestBuilder(session: try await client.session())
                let get = builder.add(AIJobGet(accountID: accountID, id: job.id))
                let list = try await client.send(builder).result(of: get).list
                misses = 0
                // Gone: stopped elsewhere, or past the hour the server keeps it.
                guard let next = list.first else {
                    publish?(.failed("notFound"))
                    return
                }
                let isNews = next != job
                job = next
                if isNews { publish?(AssistantAnswer(job)) }
            } catch {
                misses += 1
                if misses >= Assistant.patience {
                    publish?(.failed("offline"))
                    return
                }
            }
        }
    }
}

extension AIJob {
    fileprivate var isFinished: Bool { status == .done || status == .failed }
}

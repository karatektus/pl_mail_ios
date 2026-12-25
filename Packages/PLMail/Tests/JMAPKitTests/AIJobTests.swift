import Foundation
import Testing

@testable import JMAPKit

@Suite("The assistant's jobs")
struct AIJobTests {
    private func decode<T: Decodable>(_ json: String, as type: T.Type = T.self) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    private func json(_ call: AIJobSet) throws -> [String: Any] {
        try #require(
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(call.arguments))
                as? [String: Any])
    }

    @Test("a feature that is not listed is not offered")
    func capability() throws {
        let some: AICapability = try decode(
            """
            {"features": {"summary": {"minMessages": 3}, "translation": {"language": null},
                          "horoscope": {"sign": "leo"}}}
            """)
        #expect(some.summary?.minMessages == 3)
        #expect(some.translation == .init(language: nil))
        #expect(some.writing == nil)

        // How PHP spells a map with nothing in it.
        let none: AICapability = try decode(#"{"features": []}"#)
        #expect(none == AICapability())
    }

    @Test("a job names its feature and says what it is about")
    func create() throws {
        let call = AIJobSet(
            accountID: AccountID("1"), input: .summary(threadID: "22", full: true),
            onlyStored: true)
        let job = try #require(
            (try json(call)["create"] as? [String: Any])?["job"] as? [String: Any])
        #expect(job["feature"] as? String == "summary")
        #expect(job["onlyStored"] as? Bool == true)
        #expect((job["input"] as? [String: Any])?["threadId"] as? String == "22")
        #expect((job["input"] as? [String: Any])?["full"] as? Bool == true)
    }

    @Test("an instruction left alone is left out, an emptied one is said")
    func instruction() throws {
        func input(_ prompt: String?) throws -> [String: Any] {
            let call = AIJobSet(
                accountID: AccountID("1"),
                input: .writing(
                    task: "formal", draft: "hi", subject: "", inReplyToEmailID: nil,
                    systemPrompt: prompt))
            let job = (try json(call)["create"] as? [String: Any])?["job"] as? [String: Any]
            return try #require(job?["input"] as? [String: Any])
        }
        #expect(try input(nil)["systemPrompt"] == nil)
        #expect(try input("")["systemPrompt"] as? String == "")
        #expect(try input(nil)["inReplyToEmailId"] == nil)
    }

    @Test("a state nobody has heard of is a job still going")
    func status() throws {
        let job: AIJob = try decode(#"{"id": "9", "status": "queued", "text": ""}"#)
        #expect(job.status == .waiting)
    }
}

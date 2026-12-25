import Foundation
import Testing

@testable import JMAPKit

/// The live stream, taken apart. A parser that never sees an event end is a
/// connection that looks alive and says nothing, which is how it was.
@Suite("Event stream")
struct EventStreamParserTests {
    private func events(_ text: String) -> [EventStreamParser.Event] {
        var parser = EventStreamParser()
        return text.utf8.compactMap { parser.take($0) }
    }

    @Test("an empty line ends an event, and each is handed on once")
    func splits() {
        let found = events(
            "event: state\ndata: {\"a\":1}\n\nevent: ping\n\nevent: state\ndata: {}\n\n")

        #expect(
            found == [.init(name: "state", data: "{\"a\":1}"), .init(name: "state", data: "{}")])
    }

    @Test("an event is not handed on before it has ended")
    func waits() {
        #expect(events("event: state\ndata: {}\n").isEmpty)
    }

    @Test("every line ending the format allows is one line ending")
    func endings() {
        let expected = [EventStreamParser.Event(name: "state", data: "x")]

        #expect(events("event: state\r\ndata: x\r\n\r\n") == expected)
        #expect(events("event: state\rdata: x\r\r") == expected)
    }

    @Test("comments are nothing, and several data lines are one text")
    func dataLines() {
        #expect(
            events(": hello\n\ndata:first\ndata:  second\n\n")
                == [.init(name: "", data: "first\n second")])
    }

    @Test("a character of several bytes survives")
    func utf8() {
        #expect(events("data: Grüße\n\n").map(\.data) == ["Grüße"])
    }
}

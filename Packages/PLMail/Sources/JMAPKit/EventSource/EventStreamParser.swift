import Foundation

/// Takes a `text/event-stream` apart, byte by byte.
///
/// Not `AsyncBytes.lines`: that skips empty lines, and an empty line is what
/// ends an event. Read through it, every event was collected and none was ever
/// handed on, while the connection looked perfectly alive.
struct EventStreamParser {
    struct Event: Hashable, Sendable {
        var name: String
        var data: String
    }

    private var line: [UInt8] = []
    private var name = ""
    private var data: [String] = []
    /// The last byte was a carriage return, which a line feed may still
    /// complete to one line ending.
    private var endedOnReturn = false

    /// Takes the next byte.
    ///
    /// - Parameter byte: As it came off the wire.
    /// - Returns: The event this byte completed, if it did.
    mutating func take(_ byte: UInt8) -> Event? {
        let isFeed = byte == UInt8(ascii: "\n")
        let completesReturn = endedOnReturn && isFeed
        endedOnReturn = byte == UInt8(ascii: "\r")

        if completesReturn { return nil }

        guard isFeed || endedOnReturn else {
            line.append(byte)
            return nil
        }

        defer { line = [] }
        return end(of: String(decoding: line, as: UTF8.self))
    }

    private mutating func end(of line: String) -> Event? {
        guard line.isEmpty == false else {
            defer {
                name = ""
                data = []
            }
            // Pings carry no data, and comments leave nothing at all.
            return data.isEmpty
                ? nil : Event(name: name, data: data.joined(separator: "\n"))
        }

        let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        let value = parts.count > 1 ? String(parts[1]) : ""
        // One leading space belongs to the format, any further to the value.
        let trimmed = value.hasPrefix(" ") ? String(value.dropFirst()) : value

        switch parts[0] {
        case "event": name = trimmed
        case "data": data.append(trimmed)
        default: break
        }
        return nil
    }
}

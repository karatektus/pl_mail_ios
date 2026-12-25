import Foundation

/// One MIME entity, parsed: just enough of RFC 2045–2047 and 2231 for a
/// message plMail decrypted on the device, whose inner entity the server
/// never saw and so never parsed.
public struct MIMEEntity: Sendable {
    public var headers: [(name: String, value: String)]
    /// `type/subtype`, lowercased; `text/plain` when the header is missing.
    public var mediaType: String
    public var parameters: [String: String]
    /// The body with its transfer encoding undone. Empty for a multipart.
    public var body: Data
    public var parts: [MIMEEntity]

    public init(_ data: Data) {
        let bytes = [UInt8](data)
        let (headerEnd, bodyStart) = Self.splitHeaders(bytes)
        headers = Self.parseHeaders(Array(bytes[0..<headerEnd]))
        let (type, parameters) = Self.parseValue(
            headers.first { $0.name.lowercased() == "content-type" }?.value ?? "text/plain")
        mediaType = type.isEmpty ? "text/plain" : type
        self.parameters = parameters
        let raw = Array(bytes[bodyStart...])
        if mediaType.hasPrefix("multipart/"), let boundary = parameters["boundary"],
            boundary.isEmpty == false
        {
            parts = Self.split(raw, boundary: boundary).map { MIMEEntity(Data($0)) }
            body = Data()
        } else {
            parts = []
            let encoding =
                headers.first { $0.name.lowercased() == "content-transfer-encoding" }?.value
                .trimmingCharacters(in: .whitespaces).lowercased() ?? ""
            body = Self.decodeTransfer(raw, encoding: encoding)
        }
    }

    /// A header's value with RFC 2047 words decoded.
    public func header(_ name: String) -> String? {
        headers.first { $0.name.lowercased() == name.lowercased() }.map {
            Self.decodeWords($0.value)
        }
    }

    public var disposition: String? {
        header("Content-Disposition").map { Self.parseValue($0).0 }
    }

    public var filename: String? {
        if let value = header("Content-Disposition"),
            let name = Self.parseValue(value).1["filename"]
        {
            return name
        }
        return parameters["name"]
    }

    public var contentID: String? {
        header("Content-ID").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "<> \t")) }
    }

    /// The body as text, in its declared charset (UTF-8 when unknown).
    public var text: String? {
        let charset = parameters["charset"]?.lowercased() ?? "utf-8"
        let encoding = Self.encoding(named: charset) ?? .utf8
        return String(data: body, encoding: encoding) ?? String(decoding: body, as: UTF8.self)
    }

    /// Every leaf, depth first.
    public var leaves: [MIMEEntity] {
        parts.isEmpty ? [self] : parts.flatMap(\.leaves)
    }

    /// The first part of a multipart, byte for byte as it was sent: what a
    /// detached signature is over. The line break before a delimiter belongs
    /// to the delimiter.
    static func firstPart(of data: Data, boundary: String) -> Data? {
        let bytes = [UInt8](data)
        let (_, bodyStart) = splitHeaders(bytes)
        return split(Array(bytes[bodyStart...]), boundary: boundary).first.map { Data($0) }
    }

    // MARK: - Parsing

    private static func splitHeaders(_ bytes: [UInt8]) -> (Int, Int) {
        var index = 0
        while index < bytes.count {
            if bytes[index] == 0x0A {
                if index + 1 < bytes.count, bytes[index + 1] == 0x0A { return (index, index + 2) }
                if index + 2 < bytes.count, bytes[index + 1] == 0x0D, bytes[index + 2] == 0x0A {
                    return (index, index + 3)
                }
            }
            if index == 0, bytes[index] == 0x0D || bytes[index] == 0x0A {
                // No headers at all: the body starts right away.
                return (0, bytes[0] == 0x0D && bytes.count > 1 ? 2 : 1)
            }
            index += 1
        }
        return (bytes.count, bytes.count)
    }

    private static func parseHeaders(_ bytes: [UInt8]) -> [(name: String, value: String)] {
        // The block ends before the blank line's line feed, so the last line
        // may still carry its carriage return.
        let text = String(decoding: bytes, as: UTF8.self).replacingOccurrences(of: "\r", with: "")
        var result: [(name: String, value: String)] = []
        for line in text.split(separator: "\n") {
            if let first = line.first, first == " " || first == "\t", result.isEmpty == false {
                result[result.count - 1].value += " " + line.trimmingCharacters(in: .whitespaces)
            } else if let colon = line.firstIndex(of: ":") {
                result.append(
                    (
                        String(line[..<colon]).trimmingCharacters(in: .whitespaces),
                        String(line[line.index(after: colon)...]).trimmingCharacters(
                            in: .whitespaces)
                    ))
            }
        }
        return result
    }

    /// `type; name=value; name*=utf-8''escaped` → the type and parameters.
    static func parseValue(_ value: String) -> (String, [String: String]) {
        var pieces: [String] = []
        var current = ""
        var quoted = false
        for character in value {
            if character == "\"" { quoted.toggle() }
            if character == ";", quoted == false {
                pieces.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        pieces.append(current)
        let type = pieces.first?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
        var parameters: [String: String] = [:]
        for piece in pieces.dropFirst() {
            guard let equals = piece.firstIndex(of: "=") else { continue }
            var name = piece[..<equals].trimmingCharacters(in: .whitespaces).lowercased()
            var raw = piece[piece.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            if raw.hasPrefix("\""), raw.hasSuffix("\""), raw.count >= 2 {
                raw = String(raw.dropFirst().dropLast()).replacingOccurrences(
                    of: "\\\"", with: "\"")
            }
            if name.hasSuffix("*") {
                name.removeLast()
                let segments = raw.split(
                    separator: "'", maxSplits: 2, omittingEmptySubsequences: false)
                if segments.count == 3 {
                    raw = String(segments[2]).removingPercentEncoding ?? String(segments[2])
                }
            }
            parameters[name] = decodeWords(raw)
        }
        return (type, parameters)
    }

    private static func split(_ bytes: [UInt8], boundary: String) -> [[UInt8]] {
        let marker = Array("--\(boundary)".utf8)
        var lineStarts = [0]
        for (index, byte) in bytes.enumerated() where byte == 0x0A { lineStarts.append(index + 1) }
        var parts: [[UInt8]] = []
        var start: Int?
        for lineStart in lineStarts where lineStart + marker.count <= bytes.count {
            guard Array(bytes[lineStart..<lineStart + marker.count]) == marker else { continue }
            if let begin = start {
                var end = lineStart
                if end > begin, bytes[end - 1] == 0x0A { end -= 1 }
                if end > begin, bytes[end - 1] == 0x0D { end -= 1 }
                parts.append(Array(bytes[begin..<max(begin, end)]))
            }
            let after = lineStart + marker.count
            if after + 1 < bytes.count, bytes[after] == 0x2D, bytes[after + 1] == 0x2D {
                return parts
            }
            var next = after
            while next < bytes.count, bytes[next] != 0x0A { next += 1 }
            start = min(next + 1, bytes.count)
        }
        return parts
    }

    private static func decodeTransfer(_ bytes: [UInt8], encoding: String) -> Data {
        switch encoding {
        case "base64":
            let text = String(decoding: bytes.filter { $0 > 0x20 }, as: UTF8.self)
            return Data(base64Encoded: text, options: .ignoreUnknownCharacters) ?? Data(bytes)
        case "quoted-printable":
            return Data(quotedPrintable(bytes, header: false))
        default:
            return Data(bytes)
        }
    }

    private static func quotedPrintable(_ bytes: [UInt8], header: Bool) -> [UInt8] {
        var out: [UInt8] = []
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            if byte == 0x3D {
                if index + 1 < bytes.count, bytes[index + 1] == 0x0A {
                    index += 2
                    continue
                }
                if index + 2 < bytes.count, bytes[index + 1] == 0x0D, bytes[index + 2] == 0x0A {
                    index += 3
                    continue
                }
                if index + 2 < bytes.count,
                    let value = UInt8(
                        String(decoding: bytes[index + 1...index + 2], as: UTF8.self), radix: 16)
                {
                    out.append(value)
                    index += 3
                    continue
                }
            }
            out.append(header && byte == 0x5F ? 0x20 : byte)
            index += 1
        }
        return out
    }

    /// RFC 2047 encoded words; whitespace between two of them goes.
    static func decodeWords(_ value: String) -> String {
        guard value.contains("=?") else { return value }
        let pattern = /=\?([^?]+)\?([bBqQ])\?([^?]*)\?=/
        var result = ""
        var rest = Substring(value)
        var lastWasWord = false
        while let match = rest.firstMatch(of: pattern) {
            let between = rest[..<match.range.lowerBound]
            if lastWasWord == false || between.contains(where: { $0.isWhitespace == false }) {
                result += between
            }
            let charset = String(match.1).lowercased()
            let payload = String(match.3)
            let bytes: [UInt8]
            if match.2.lowercased() == "b" {
                bytes = [UInt8](
                    Data(base64Encoded: payload, options: .ignoreUnknownCharacters) ?? Data())
            } else {
                bytes = quotedPrintable(Array(payload.utf8), header: true)
            }
            let encoding = encoding(named: charset) ?? .utf8
            result +=
                String(data: Data(bytes), encoding: encoding)
                ?? String(decoding: bytes, as: UTF8.self)
            rest = rest[match.range.upperBound...]
            lastWasWord = true
        }
        return result + rest
    }

    private static func encoding(named charset: String) -> String.Encoding? {
        let cf = CFStringConvertIANACharSetNameToEncoding(charset as CFString)
        guard cf != kCFStringEncodingInvalidId else { return nil }
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
    }
}

import Foundation

/// ASCII armor (RFC 9580 §6): base64 between BEGIN and END lines, with a
/// CRC-24 checksum line.
public enum Armor {
    public enum Kind: String, Sendable {
        case message = "MESSAGE"
        case publicKey = "PUBLIC KEY BLOCK"
        case privateKey = "PRIVATE KEY BLOCK"
        case signature = "SIGNATURE"
    }

    /// The binary inside the first armored block of `text`.
    public static func decode(_ text: String) throws -> [UInt8] {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").split(
            separator: "\n", omittingEmptySubsequences: false
        )
        guard let begin = lines.firstIndex(where: { $0.hasPrefix("-----BEGIN PGP ") }) else {
            throw PGPError.malformed("no armor")
        }
        var index = begin + 1
        // Armor headers ("Version: …", "Comment: …") end at the first blank line.
        while index < lines.count,
            lines[index].trimmingCharacters(in: .whitespaces).isEmpty == false,
            lines[index].contains(": ")
        {
            index += 1
        }
        var body = ""
        while index < lines.count {
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            index += 1
            if line.hasPrefix("-----END ") || (line.hasPrefix("=") && line.count == 5) { break }
            body += line
        }
        guard let data = Data(base64Encoded: body) else { throw PGPError.malformed("armor base64") }
        return [UInt8](data)
    }

    public static func encode(_ bytes: [UInt8], as kind: Kind) -> String {
        let base64 = Data(bytes).base64EncodedString(options: [
            .lineLength64Characters, .endLineWithLineFeed,
        ])
        let crc = crc24(bytes)
        let checksum = Data([UInt8(crc >> 16 & 0xff), UInt8(crc >> 8 & 0xff), UInt8(crc & 0xff)])
            .base64EncodedString()
        return
            "-----BEGIN PGP \(kind.rawValue)-----\n\n\(base64)\n=\(checksum)\n-----END PGP \(kind.rawValue)-----\n"
    }

    static func crc24(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xB7_04CE
        for byte in bytes {
            crc ^= UInt32(byte) << 16
            for _ in 0..<8 {
                crc <<= 1
                if crc & 0x100_0000 != 0 { crc ^= 0x186_4CFB }
            }
        }
        return crc & 0xFF_FFFF
    }
}

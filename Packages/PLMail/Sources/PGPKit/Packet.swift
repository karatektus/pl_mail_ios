import Foundation

/// One OpenPGP packet: its tag and its body.
public struct Packet: Sendable, Equatable {
    public enum Tag: Int, Sendable {
        case publicKeyEncryptedSessionKey = 1
        case signature = 2
        case symmetricKeyEncryptedSessionKey = 3
        case onePassSignature = 4
        case secretKey = 5
        case publicKey = 6
        case secretSubkey = 7
        case compressedData = 8
        case symmetricallyEncryptedData = 9
        case marker = 10
        case literalData = 11
        case trust = 12
        case userID = 13
        case publicSubkey = 14
        case userAttribute = 17
        case encryptedProtectedData = 18
        case modificationDetectionCode = 19
        case padding = 21
    }

    public var tag: Int
    public var body: [UInt8]

    public init(tag: Int, body: [UInt8]) {
        self.tag = tag
        self.body = body
    }

    public init(_ tag: Tag, body: [UInt8]) {
        self.init(tag: tag.rawValue, body: body)
    }

    /// Splits a packet sequence, old and new header formats and partial
    /// body lengths included.
    public static func parse(_ bytes: [UInt8]) throws -> [Packet] {
        var reader = ByteReader(bytes)
        var packets: [Packet] = []
        while reader.isAtEnd == false {
            let header = try reader.u8()
            guard header & 0x80 != 0 else { throw PGPError.malformed("packet header") }
            if header & 0x40 != 0 {
                let tag = Int(header & 0x3f)
                var body: [UInt8] = []
                while true {
                    let first = Int(try reader.u8())
                    if first < 192 {
                        body += try reader.take(first)
                        break
                    } else if first < 224 {
                        let length = (first - 192) << 8 + Int(try reader.u8()) + 192
                        body += try reader.take(length)
                        break
                    } else if first == 255 {
                        body += try reader.take(Int(try reader.u32()))
                        break
                    } else {
                        body += try reader.take(1 << (first & 0x1f))
                    }
                }
                packets.append(Packet(tag: tag, body: body))
            } else {
                let tag = Int(header >> 2 & 0x0f)
                let length: Int
                switch header & 0x03 {
                case 0: length = Int(try reader.u8())
                case 1: length = try reader.u16()
                case 2: length = Int(try reader.u32())
                default: length = reader.remaining
                }
                packets.append(Packet(tag: tag, body: try reader.take(length)))
            }
        }
        return packets
    }

    /// The packet with a new-format header and a definite length.
    public var serialized: [UInt8] {
        var out: [UInt8] = [0xC0 | UInt8(tag)]
        let length = body.count
        if length < 192 {
            out.append(UInt8(length))
        } else if length < 8384 {
            let value = length - 192
            out.append(UInt8(value >> 8 + 192))
            out.append(UInt8(value & 0xff))
        } else {
            out.append(0xff)
            out.appendU32(UInt32(length))
        }
        return out + body
    }

    public static func serialize(_ packets: [Packet]) -> [UInt8] {
        packets.flatMap(\.serialized)
    }
}

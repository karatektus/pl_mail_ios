import Foundation

/// What can go wrong reading or making OpenPGP data.
public enum PGPError: Error, Equatable, Sendable {
    /// The data is not what OpenPGP says it should be.
    case malformed(String)
    /// Valid OpenPGP this implementation does not handle.
    case unsupported(String)
    /// The passphrase does not open the key.
    case wrongPassphrase
    /// None of the keys given can open the message.
    case noMatchingKey
    /// The message was changed after it was encrypted.
    case integrity
    /// A cryptographic primitive refused its input.
    case crypto(String)
}

/// Reads big-endian OpenPGP fields from a byte array.
struct ByteReader {
    let bytes: [UInt8]
    private(set) var offset: Int

    init(_ bytes: [UInt8], offset: Int = 0) {
        self.bytes = bytes
        self.offset = offset
    }

    var isAtEnd: Bool { offset >= bytes.count }
    var remaining: Int { bytes.count - offset }

    mutating func u8() throws -> UInt8 {
        guard offset < bytes.count else { throw PGPError.malformed("truncated") }
        defer { offset += 1 }
        return bytes[offset]
    }

    mutating func u16() throws -> Int {
        Int(try u8()) << 8 | Int(try u8())
    }

    mutating func u32() throws -> UInt32 {
        var value: UInt32 = 0
        for _ in 0..<4 { value = value << 8 | UInt32(try u8()) }
        return value
    }

    mutating func take(_ count: Int) throws -> [UInt8] {
        guard count >= 0, count <= remaining else { throw PGPError.malformed("truncated") }
        defer { offset += count }
        return Array(bytes[offset..<offset + count])
    }

    mutating func rest() -> [UInt8] {
        defer { offset = bytes.count }
        return Array(bytes[offset...])
    }

    /// A multiprecision integer: a two-octet bit count, then the bytes.
    mutating func mpi() throws -> [UInt8] {
        let bits = try u16()
        return try take((bits + 7) / 8)
    }
}

extension Array where Element == UInt8 {
    mutating func appendU16(_ value: Int) {
        append(UInt8(value >> 8 & 0xff))
        append(UInt8(value & 0xff))
    }

    mutating func appendU32(_ value: UInt32) {
        for shift in stride(from: 24, through: 0, by: -8) {
            append(UInt8(value >> UInt32(shift) & 0xff))
        }
    }

    /// Appends a multiprecision integer, leading zero bytes stripped.
    mutating func appendMPI(_ value: [UInt8]) {
        let trimmed = Array(value.drop { $0 == 0 })
        guard let first = trimmed.first else {
            appendU16(0)
            return
        }
        appendU16((trimmed.count - 1) * 8 + (8 - first.leadingZeroBitCount))
        append(contentsOf: trimmed)
    }

    /// Left-pads to `length` with zero bytes (MPIs drop leading zeros).
    func padded(to length: Int) -> [UInt8] {
        count >= length ? self : [UInt8](repeating: 0, count: length - count) + self
    }
}

/// Random bytes from the system generator.
func randomBytes(_ count: Int) -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: count)
    let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
    precondition(status == errSecSuccess, "The system random generator failed.")
    return bytes
}

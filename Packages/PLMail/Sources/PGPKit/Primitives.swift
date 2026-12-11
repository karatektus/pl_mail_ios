import CommonCrypto
import CryptoKit
import Foundation

/// OpenPGP hash algorithm ids (RFC 9580 §9.5).
public enum HashAlgorithm: UInt8, Sendable {
    case sha1 = 2
    case sha256 = 8
    case sha384 = 9
    case sha512 = 10
    case sha224 = 11

    func digest(_ data: [UInt8]) -> [UInt8] {
        switch self {
        case .sha1: [UInt8](Insecure.SHA1.hash(data: data))
        case .sha256: [UInt8](SHA256.hash(data: data))
        case .sha384: [UInt8](SHA384.hash(data: data))
        case .sha512: [UInt8](SHA512.hash(data: data))
        case .sha224:
            {
                var out = [UInt8](repeating: 0, count: Int(CC_SHA224_DIGEST_LENGTH))
                _ = data.withUnsafeBytes { CC_SHA224($0.baseAddress, CC_LONG(data.count), &out) }
                return out
            }()
        }
    }

    var length: Int {
        switch self {
        case .sha1: 20
        case .sha224: 28
        case .sha256: 32
        case .sha384: 48
        case .sha512: 64
        }
    }
}

/// OpenPGP symmetric algorithm ids; AES only.
public enum SymmetricAlgorithm: UInt8, Sendable {
    case aes128 = 7
    case aes192 = 8
    case aes256 = 9

    var keyLength: Int {
        switch self {
        case .aes128: 16
        case .aes192: 24
        case .aes256: 32
        }
    }

    static let blockSize = 16

    init(id: UInt8) throws {
        guard let algorithm = SymmetricAlgorithm(rawValue: id) else {
            throw PGPError.unsupported("symmetric algorithm \(id)")
        }
        self = algorithm
    }
}

enum Primitives {
    /// AES in full-block CFB mode, as OpenPGP uses it (no resync).
    static func cfb(
        _ data: [UInt8], key: [UInt8], iv: [UInt8], encrypt: Bool
    ) throws -> [UInt8] {
        var cryptor: CCCryptorRef?
        var status = CCCryptorCreateWithMode(
            CCOperation(encrypt ? kCCEncrypt : kCCDecrypt), CCMode(kCCModeCFB),
            CCAlgorithm(kCCAlgorithmAES), CCPadding(ccNoPadding), iv, key, key.count,
            nil, 0, 0, 0, &cryptor)
        guard status == kCCSuccess, let cryptor else { throw PGPError.crypto("cfb setup") }
        defer { CCCryptorRelease(cryptor) }
        var out = [UInt8](repeating: 0, count: data.count)
        var moved = 0
        status = CCCryptorUpdate(cryptor, data, data.count, &out, out.count, &moved)
        guard status == kCCSuccess, moved == data.count else { throw PGPError.crypto("cfb") }
        return out
    }

    /// RFC 3394 AES key wrap.
    static func wrap(_ key: [UInt8], with kek: [UInt8]) throws -> [UInt8] {
        var out = [UInt8](
            repeating: 0, count: CCSymmetricWrappedSize(CCWrappingAlgorithm(kCCWRAPAES), key.count))
        var length = out.count
        let status = CCSymmetricKeyWrap(
            CCWrappingAlgorithm(kCCWRAPAES), CCrfc3394_iv, CCrfc3394_ivLen, kek, kek.count, key,
            key.count,
            &out, &length)
        guard status == kCCSuccess else { throw PGPError.crypto("key wrap") }
        return Array(out.prefix(length))
    }

    static func unwrap(_ wrapped: [UInt8], with kek: [UInt8]) throws -> [UInt8] {
        var out = [UInt8](
            repeating: 0,
            count: CCSymmetricUnwrappedSize(CCWrappingAlgorithm(kCCWRAPAES), wrapped.count))
        var length = out.count
        let status = CCSymmetricKeyUnwrap(
            CCWrappingAlgorithm(kCCWRAPAES), CCrfc3394_iv, CCrfc3394_ivLen, kek, kek.count, wrapped,
            wrapped.count, &out, &length)
        guard status == kCCSuccess else { throw PGPError.noMatchingKey }
        return Array(out.prefix(length))
    }

    /// The two-octet sum OpenPGP appends to a session key.
    static func checksum(_ bytes: [UInt8]) -> [UInt8] {
        let sum = bytes.reduce(0) { ($0 + Int($1)) & 0xffff }
        return [UInt8(sum >> 8), UInt8(sum & 0xff)]
    }
}

/// A string-to-key specifier (RFC 9580 §3.7): simple, salted or iterated.
struct S2K: Sendable {
    var type: UInt8
    var hash: HashAlgorithm
    var salt: [UInt8]
    var count: Int

    static func read(_ reader: inout ByteReader) throws -> S2K {
        let type = try reader.u8()
        let hashID = try reader.u8()
        guard let hash = HashAlgorithm(rawValue: hashID) else {
            throw PGPError.unsupported("S2K hash \(hashID)")
        }
        switch type {
        case 0: return S2K(type: 0, hash: hash, salt: [], count: 0)
        case 1: return S2K(type: 1, hash: hash, salt: try reader.take(8), count: 0)
        case 3:
            let salt = try reader.take(8)
            let coded = Int(try reader.u8())
            return S2K(
                type: 3, hash: hash, salt: salt, count: (16 + coded & 15) << ((coded >> 4) + 6))
        default: throw PGPError.unsupported("S2K type \(type)")
        }
    }

    /// The key a passphrase becomes, hashed with as many preloaded contexts
    /// as the key length needs. Streamed: an iterated count is megabytes.
    func key(from passphrase: [UInt8], length: Int) -> [UInt8] {
        var out: [UInt8] = []
        var context = 0
        let material = salt + passphrase
        let total = type == 3 ? max(count, material.count) : material.count
        while out.count < length {
            out += Self.stream(hash, zeros: context, material: material, total: total)
            context += 1
        }
        return Array(out.prefix(length))
    }

    private static func stream(
        _ hash: HashAlgorithm, zeros: Int, material: [UInt8], total: Int
    ) -> [UInt8] {
        switch hash {
        case .sha1: run(Insecure.SHA1(), zeros, material, total)
        case .sha256: run(SHA256(), zeros, material, total)
        case .sha384: run(SHA384(), zeros, material, total)
        case .sha512: run(SHA512(), zeros, material, total)
        case .sha224: hash.digest([UInt8](repeating: 0, count: zeros) + repeated(material, total))
        }
    }

    private static func run<H: HashFunction>(
        _ hasher: H, _ zeros: Int, _ material: [UInt8], _ total: Int
    ) -> [UInt8] {
        var hasher = hasher
        if zeros > 0 { hasher.update(data: [UInt8](repeating: 0, count: zeros)) }
        // A block of whole repetitions, fed as often as it fits, then the tail.
        let block = repeated(
            material, max(material.count, 65_536 / max(material.count, 1) * material.count))
        var left = total
        while left >= block.count {
            hasher.update(data: block)
            left -= block.count
        }
        if left > 0 { hasher.update(data: block.prefix(left)) }
        return [UInt8](hasher.finalize())
    }

    private static func repeated(_ material: [UInt8], _ total: Int) -> [UInt8] {
        guard material.isEmpty == false else { return [] }
        var out: [UInt8] = []
        out.reserveCapacity(total + material.count)
        while out.count < total { out += material }
        return Array(out.prefix(total))
    }
}

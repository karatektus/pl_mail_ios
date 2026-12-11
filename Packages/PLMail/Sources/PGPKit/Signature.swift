import CryptoKit
import Foundation
import Security

/// A v4 signature packet.
struct Signature: Sendable {
    let type: UInt8
    let algorithm: UInt8
    let hash: HashAlgorithm
    /// Version through the hashed subpackets: what the hash covers.
    let hashedPart: [UInt8]
    let hashedSubpackets: [(type: UInt8, data: [UInt8])]
    let unhashedSubpackets: [(type: UInt8, data: [UInt8])]
    let left16: [UInt8]
    let values: [[UInt8]]

    init(body: [UInt8]) throws {
        var reader = ByteReader(body)
        let version = try reader.u8()
        guard version == 4 else { throw PGPError.unsupported("signature version \(version)") }
        type = try reader.u8()
        algorithm = try reader.u8()
        let hashID = try reader.u8()
        guard let hash = HashAlgorithm(rawValue: hashID) else {
            throw PGPError.unsupported("signature hash \(hashID)")
        }
        self.hash = hash
        let hashedLength = try reader.u16()
        let hashed = try reader.take(hashedLength)
        hashedPart = Array(body.prefix(reader.offset))
        let unhashed = try reader.take(try reader.u16())
        left16 = try reader.take(2)
        var values: [[UInt8]] = []
        if algorithm == PublicKeyAlgorithm.ed25519.rawValue {
            values = [try reader.take(64)]
        } else {
            while reader.isAtEnd == false { values.append(try reader.mpi()) }
        }
        self.values = values
        hashedSubpackets = try Self.subpackets(hashed)
        unhashedSubpackets = try Self.subpackets(unhashed)
    }

    static func subpackets(_ bytes: [UInt8]) throws -> [(type: UInt8, data: [UInt8])] {
        var reader = ByteReader(bytes)
        var out: [(type: UInt8, data: [UInt8])] = []
        while reader.isAtEnd == false {
            let first = Int(try reader.u8())
            let length: Int
            if first < 192 {
                length = first
            } else if first < 255 {
                length = (first - 192) << 8 + Int(try reader.u8()) + 192
            } else {
                length = Int(try reader.u32())
            }
            guard length > 0 else { throw PGPError.malformed("subpacket") }
            let type = try reader.u8() & 0x7f
            out.append((type, try reader.take(length - 1)))
        }
        return out
    }

    private func subpacket(_ type: UInt8) -> [UInt8]? {
        hashedSubpackets.first { $0.type == type }?.data
    }

    var keyFlags: UInt8? { subpacket(27)?.first }

    var keyExpiration: UInt32? {
        guard let data = subpacket(9), data.count == 4 else { return nil }
        var reader = ByteReader(data)
        return try? reader.u32()
    }

    /// The issuer, by key id: from the fingerprint subpacket when present.
    var issuerKeyID: [UInt8]? {
        let all = hashedSubpackets + unhashedSubpackets
        if let fingerprint = all.first(where: { $0.type == 33 })?.data, fingerprint.count == 21 {
            return Array(fingerprint.suffix(8))
        }
        return all.first { $0.type == 16 }?.data
    }

    var created: Date? {
        guard let data = subpacket(2), data.count == 4 else { return nil }
        var reader = ByteReader(data)
        return (try? reader.u32()).map { Date(timeIntervalSince1970: TimeInterval($0)) }
    }

    /// The digest over a document (types 0x00 binary, 0x01 text).
    func digest(document: [UInt8]) -> [UInt8] {
        let data = type == 0x01 ? Self.canonicalText(document) : document
        var trailer: [UInt8] = [0x04, 0xff]
        trailer.appendU32(UInt32(hashedPart.count))
        return hash.digest(data + hashedPart + trailer)
    }

    static func canonicalText(_ bytes: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count + bytes.count / 40)
        var previous: UInt8 = 0
        for byte in bytes {
            if byte == 0x0a, previous != 0x0d { out.append(0x0d) }
            out.append(byte)
            previous = byte
        }
        return out
    }

    /// Whether `key` made this signature over `document`.
    func verify(document: [UInt8], with key: PublicKeyPacket) -> Bool {
        let digest = digest(document: document)
        guard digest.prefix(2).elementsEqual(left16) else { return false }
        switch key.material {
        case .eddsaLegacy(let point), .ed25519(let point):
            let raw = point.count == 33 ? Array(point.dropFirst()) : point
            let signature: [UInt8] =
                values.count == 2
                ? values[0].padded(to: 32) + values[1].padded(to: 32) : values.first ?? []
            guard let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: raw) else {
                return false
            }
            return publicKey.isValidSignature(signature, for: digest)
        case .ecdsa(let curve, let point):
            guard values.count == 2 else { return false }
            return Self.verifyECDSA(
                curve: curve, point: point, r: values[0], s: values[1], digest: digest)
        case .rsa(let n, let e):
            guard let value = values.first else { return false }
            return Self.verifyRSA(
                n: n, e: e, signature: value.padded(to: n.count), digest: digest, hash: hash)
        default:
            return false
        }
    }

    private static func verifyECDSA(
        curve: Curve, point: [UInt8], r: [UInt8], s: [UInt8], digest: [UInt8]
    ) -> Bool {
        let size: Int
        switch curve {
        case .p256: size = 32
        case .p384: size = 48
        case .p521: size = 66
        default: return false
        }
        let raw = Data(r.padded(to: size) + s.padded(to: size))
        let data = Data(digest)
        switch curve {
        case .p256:
            guard let key = try? P256.Signing.PublicKey(x963Representation: point),
                let signature = try? P256.Signing.ECDSASignature(rawRepresentation: raw)
            else { return false }
            return key.isValidSignature(signature, for: PrehashedDigest(bytes: data))
        case .p384:
            guard let key = try? P384.Signing.PublicKey(x963Representation: point),
                let signature = try? P384.Signing.ECDSASignature(rawRepresentation: raw)
            else { return false }
            return key.isValidSignature(signature, for: PrehashedDigest(bytes: data))
        case .p521:
            guard let key = try? P521.Signing.PublicKey(x963Representation: point),
                let signature = try? P521.Signing.ECDSASignature(rawRepresentation: raw)
            else { return false }
            return key.isValidSignature(signature, for: PrehashedDigest(bytes: data))
        default:
            return false
        }
    }

    private static func verifyRSA(
        n: [UInt8], e: [UInt8], signature: [UInt8], digest: [UInt8], hash: HashAlgorithm
    ) -> Bool {
        guard let key = RSAKeys.publicKey(n: n, e: e) else { return false }
        let algorithm: SecKeyAlgorithm
        switch hash {
        case .sha1: algorithm = .rsaSignatureDigestPKCS1v15SHA1
        case .sha224: algorithm = .rsaSignatureDigestPKCS1v15SHA224
        case .sha256: algorithm = .rsaSignatureDigestPKCS1v15SHA256
        case .sha384: algorithm = .rsaSignatureDigestPKCS1v15SHA384
        case .sha512: algorithm = .rsaSignatureDigestPKCS1v15SHA512
        }
        return SecKeyVerifySignature(
            key, algorithm, Data(digest) as CFData, Data(signature) as CFData, nil)
    }

    /// A binary-document signature by `key` over `document`.
    static func make(
        document: [UInt8], by key: SecretKeyPacket, at date: Date = .now
    ) throws -> [UInt8] {
        guard case .ed25519(let seed) = key.secret else {
            throw PGPError.unsupported("signing with this key type")
        }
        let algorithm = key.publicKey.algorithm?.rawValue ?? PublicKeyAlgorithm.eddsaLegacy.rawValue
        var hashed: [UInt8] = []
        hashed += [5, 2]
        hashed.appendU32(UInt32(date.timeIntervalSince1970))
        hashed += [22, 33, 4] + key.publicKey.fingerprint
        var body: [UInt8] = [4, 0x00, algorithm, HashAlgorithm.sha256.rawValue]
        body.appendU16(hashed.count)
        body += hashed
        var trailer: [UInt8] = [0x04, 0xff]
        trailer.appendU32(UInt32(body.count))
        let digest = HashAlgorithm.sha256.digest(document + body + trailer)
        let unhashed: [UInt8] = [9, 16] + key.publicKey.keyID
        body.appendU16(unhashed.count)
        body += unhashed
        body += digest.prefix(2)
        let signature = try [UInt8](
            Curve25519.Signing.PrivateKey(rawRepresentation: seed).signature(for: digest))
        if algorithm == PublicKeyAlgorithm.ed25519.rawValue {
            body += signature
        } else {
            body.appendMPI(Array(signature.prefix(32)))
            body.appendMPI(Array(signature.suffix(32)))
        }
        return body
    }
}

/// A digest computed elsewhere, handed to CryptoKit's ECDSA check as is.
struct PrehashedDigest: Digest {
    static let byteCount = 64
    let bytes: Data

    func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
        try bytes.withUnsafeBytes(body)
    }

    func makeIterator() -> Data.Iterator { bytes.makeIterator() }
    var description: String { "digest" }
    func hash(into hasher: inout Hasher) { hasher.combine(bytes) }
}

/// RSA keys for the Security framework, from OpenPGP's n and e.
enum RSAKeys {
    static func publicKey(n: [UInt8], e: [UInt8]) -> SecKey? {
        let der = sequence(integer(n) + integer(e))
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPublic,
            kSecAttrKeySizeInBits: n.drop { $0 == 0 }.count * 8,
        ]
        return SecKeyCreateWithData(Data(der) as CFData, attributes as CFDictionary, nil)
    }

    private static func integer(_ bytes: [UInt8]) -> [UInt8] {
        var value = Array(bytes.drop { $0 == 0 })
        if value.first.map({ $0 & 0x80 != 0 }) ?? true { value.insert(0, at: 0) }
        return [0x02] + length(value.count) + value
    }

    private static func sequence(_ content: [UInt8]) -> [UInt8] {
        [0x30] + length(content.count) + content
    }

    private static func length(_ count: Int) -> [UInt8] {
        if count < 0x80 { return [UInt8(count)] }
        var bytes: [UInt8] = []
        var value = count
        while value > 0 {
            bytes.insert(UInt8(value & 0xff), at: 0)
            value >>= 8
        }
        return [0x80 | UInt8(bytes.count)] + bytes
    }
}

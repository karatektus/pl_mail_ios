import CryptoKit
import Foundation

/// OpenPGP public-key algorithm ids (RFC 9580 §9.1).
public enum PublicKeyAlgorithm: UInt8, Sendable {
    case rsa = 1
    case rsaEncryptOnly = 2
    case rsaSignOnly = 3
    case elgamal = 16
    case dsa = 17
    case ecdh = 18
    case ecdsa = 19
    case eddsaLegacy = 22
    case x25519 = 25
    case ed25519 = 27
}

/// Named curves by their OpenPGP OID bytes.
enum Curve: Sendable, Equatable {
    case ed25519Legacy
    case curve25519Legacy
    case p256
    case p384
    case p521

    static let oids: [([UInt8], Curve)] = [
        ([0x2B, 0x06, 0x01, 0x04, 0x01, 0xDA, 0x47, 0x0F, 0x01], .ed25519Legacy),
        ([0x2B, 0x06, 0x01, 0x04, 0x01, 0x97, 0x55, 0x01, 0x05, 0x01], .curve25519Legacy),
        ([0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07], .p256),
        ([0x2B, 0x81, 0x04, 0x00, 0x22], .p384),
        ([0x2B, 0x81, 0x04, 0x00, 0x23], .p521),
    ]

    init?(oid: [UInt8]) {
        guard let match = Self.oids.first(where: { $0.0 == oid }) else { return nil }
        self = match.1
    }
}

/// The public half of a key or subkey packet (v4).
public struct PublicKeyPacket: Sendable {
    enum Material: Sendable {
        case rsa(n: [UInt8], e: [UInt8])
        case ecdh(
            curve: Curve, oid: [UInt8], point: [UInt8], kdfHash: HashAlgorithm,
            kdfCipher: SymmetricAlgorithm)
        case ecdsa(curve: Curve, point: [UInt8])
        case eddsaLegacy(point: [UInt8])
        case x25519(point: [UInt8])
        case ed25519(point: [UInt8])
        case unsupported
    }

    public let algorithm: PublicKeyAlgorithm?
    public let created: UInt32
    let material: Material
    /// The packet body, which the fingerprint and signatures are made over.
    let body: [UInt8]
    /// Where the public part ends inside a secret key packet's body.
    let publicLength: Int

    public var fingerprint: [UInt8] {
        var data: [UInt8] = [0x99]
        data.appendU16(publicLength)
        return HashAlgorithm.sha1.digest(data + body.prefix(publicLength))
    }

    public var keyID: [UInt8] { Array(fingerprint.suffix(8)) }

    /// Upper-case hex, as plMail's server names keys.
    public var fingerprintHex: String { fingerprint.map { String(format: "%02X", $0) }.joined() }

    var canEncrypt: Bool {
        switch material {
        case .rsa, .ecdh, .x25519: algorithm != .rsaSignOnly
        default: false
        }
    }

    var canSign: Bool {
        switch material {
        case .rsa: algorithm != .rsaEncryptOnly
        case .ecdsa, .eddsaLegacy, .ed25519: true
        default: false
        }
    }

    init(body: [UInt8]) throws {
        var reader = ByteReader(body)
        let version = try reader.u8()
        guard version == 4 else { throw PGPError.unsupported("key version \(version)") }
        created = try reader.u32()
        let algorithmID = try reader.u8()
        algorithm = PublicKeyAlgorithm(rawValue: algorithmID)
        switch algorithm {
        case .rsa, .rsaEncryptOnly, .rsaSignOnly:
            material = .rsa(n: try reader.mpi(), e: try reader.mpi())
        case .ecdh:
            let oid = try reader.take(Int(try reader.u8()))
            let point = try reader.mpi()
            let kdfLength = Int(try reader.u8())
            let kdf = try reader.take(kdfLength)
            guard kdf.count == 3, let hash = HashAlgorithm(rawValue: kdf[1]) else {
                throw PGPError.unsupported("ECDH KDF")
            }
            guard let curve = Curve(oid: oid) else { throw PGPError.unsupported("ECDH curve") }
            material = .ecdh(
                curve: curve, oid: oid, point: point, kdfHash: hash,
                kdfCipher: try SymmetricAlgorithm(id: kdf[2]))
        case .ecdsa:
            let oid = try reader.take(Int(try reader.u8()))
            let point = try reader.mpi()
            guard let curve = Curve(oid: oid) else { throw PGPError.unsupported("ECDSA curve") }
            material = .ecdsa(curve: curve, point: point)
        case .eddsaLegacy:
            let oid = try reader.take(Int(try reader.u8()))
            guard Curve(oid: oid) == .ed25519Legacy else {
                throw PGPError.unsupported("EdDSA curve")
            }
            material = .eddsaLegacy(point: try reader.mpi())
        case .x25519:
            material = .x25519(point: try reader.take(32))
        case .ed25519:
            material = .ed25519(point: try reader.take(32))
        default:
            // Kept, so a key with an old DSA primary still yields its subkeys.
            material = .unsupported
            _ = reader.rest()
        }
        publicLength = reader.offset
        self.body = body
    }
}

/// The secret material of an unlocked key or subkey.
enum SecretMaterial: Sendable {
    /// X25519 private scalar, native (little-endian) order.
    case x25519([UInt8])
    /// Ed25519 seed.
    case ed25519([UInt8])
    /// NIST curve private scalar, big-endian.
    case nist(Curve, [UInt8])
    /// RSA private parameters, big-endian.
    case rsa(d: [UInt8], p: [UInt8], q: [UInt8], u: [UInt8])
}

/// A key or subkey with its secret part, possibly still locked.
public struct SecretKeyPacket: Sendable {
    public let publicKey: PublicKeyPacket
    let usage: UInt8
    let cipher: SymmetricAlgorithm?
    let s2k: S2K?
    let iv: [UInt8]
    let encrypted: [UInt8]
    private(set) var secret: SecretMaterial?

    public var isLocked: Bool { secret == nil }

    init(body: [UInt8]) throws {
        publicKey = try PublicKeyPacket(body: body)
        var reader = ByteReader(body, offset: publicKey.publicLength)
        usage = try reader.u8()
        switch usage {
        case 0:
            cipher = nil
            s2k = nil
            iv = []
            encrypted = reader.rest()
            secret = try Self.material(Array(encrypted.dropLast(2)), of: publicKey)
        case 254, 255:
            cipher = try SymmetricAlgorithm(id: try reader.u8())
            s2k = try S2K.read(&reader)
            iv = try reader.take(SymmetricAlgorithm.blockSize)
            encrypted = reader.rest()
            secret = nil
        default:
            throw PGPError.unsupported("secret key protection \(usage)")
        }
    }

    /// Opens the secret part with its passphrase.
    mutating func unlock(passphrase: [UInt8]) throws {
        guard secret == nil else { return }
        guard let cipher, let s2k else { throw PGPError.malformed("no protection") }
        let key = s2k.key(from: passphrase, length: cipher.keyLength)
        let clear = try Primitives.cfb(encrypted, key: key, iv: iv, encrypt: false)
        let material: [UInt8]
        if usage == 254 {
            guard clear.count > 20 else { throw PGPError.wrongPassphrase }
            material = Array(clear.dropLast(20))
            guard HashAlgorithm.sha1.digest(material) == Array(clear.suffix(20)) else {
                throw PGPError.wrongPassphrase
            }
        } else {
            guard clear.count > 2 else { throw PGPError.wrongPassphrase }
            material = Array(clear.dropLast(2))
            guard Primitives.checksum(material) == Array(clear.suffix(2)) else {
                throw PGPError.wrongPassphrase
            }
        }
        secret = try Self.material(material, of: publicKey)
    }

    private static func material(_ bytes: [UInt8], of key: PublicKeyPacket) throws -> SecretMaterial
    {
        var reader = ByteReader(bytes)
        switch key.material {
        case .ecdh(let curve, _, _, _, _):
            let scalar = try reader.mpi()
            if curve == .curve25519Legacy {
                // Stored as an MPI of the native key reversed.
                return .x25519(Array(scalar.padded(to: 32).reversed()))
            }
            return .nist(curve, scalar)
        case .eddsaLegacy:
            return .ed25519(try reader.mpi().padded(to: 32))
        case .ecdsa(let curve, _):
            return .nist(curve, try reader.mpi())
        case .x25519:
            return .x25519(try reader.take(32))
        case .ed25519:
            return .ed25519(try reader.take(32))
        case .rsa:
            return .rsa(
                d: try reader.mpi(), p: try reader.mpi(), q: try reader.mpi(), u: try reader.mpi())
        case .unsupported:
            throw PGPError.unsupported("key algorithm")
        }
    }
}

/// A transferable public key: the primary key, its user ids and its
/// subkeys, with what each subkey's binding signature says it is for.
public struct PublicKey: Sendable {
    public let primary: PublicKeyPacket
    public let userIDs: [String]
    let subkeys: [(key: PublicKeyPacket, flags: UInt8?, expires: UInt32?, revoked: Bool)]

    public init(armored: String) throws {
        try self.init(bytes: try Armor.decode(armored))
    }

    public init(bytes: [UInt8]) throws {
        let packets = try Packet.parse(bytes)
        guard let first = packets.first,
            first.tag == Packet.Tag.publicKey.rawValue || first.tag == Packet.Tag.secretKey.rawValue
        else { throw PGPError.malformed("not a key") }
        primary = try PublicKeyPacket(body: first.body)
        var userIDs: [String] = []
        var subkeys: [(key: PublicKeyPacket, flags: UInt8?, expires: UInt32?, revoked: Bool)] = []
        for packet in packets.dropFirst() {
            switch packet.tag {
            case Packet.Tag.userID.rawValue:
                userIDs.append(String(decoding: packet.body, as: UTF8.self))
            case Packet.Tag.publicSubkey.rawValue, Packet.Tag.secretSubkey.rawValue:
                if let key = try? PublicKeyPacket(body: packet.body) {
                    subkeys.append((key, nil, nil, false))
                }
            case Packet.Tag.signature.rawValue:
                guard subkeys.isEmpty == false,
                    let signature = try? Signature(body: packet.body)
                else { continue }
                let last = subkeys.count - 1
                if signature.type == 0x18 {
                    subkeys[last].flags = signature.keyFlags ?? subkeys[last].flags
                    subkeys[last].expires = signature.keyExpiration.map {
                        subkeys[last].key.created + $0
                    }
                } else if signature.type == 0x28 {
                    subkeys[last].revoked = true
                }
            default:
                continue
            }
        }
        self.userIDs = userIDs
        self.subkeys = subkeys
    }

    /// The newest usable encryption subkey, else an encryption-capable
    /// primary key.
    public func encryptionKey(at date: Date = .now) -> PublicKeyPacket? {
        let now = UInt32(date.timeIntervalSince1970)
        let usable = subkeys.filter { entry in
            entry.revoked == false && entry.key.canEncrypt
                && (entry.flags.map { $0 & 0x0C != 0 } ?? true)
                && (entry.expires.map { $0 > now } ?? true)
        }
        return usable.max { $0.key.created < $1.key.created }?.key
            ?? (primary.canEncrypt ? primary : nil)
    }

    /// Every key a signature by this key may come from.
    var verificationKeys: [PublicKeyPacket] {
        [primary] + subkeys.map(\.key).filter(\.canSign)
    }
}

/// A transferable secret key: what decrypts and signs.
public struct SecretKey: Sendable {
    public let publicKey: PublicKey
    var packets: [SecretKeyPacket]

    public init(armored: String) throws {
        try self.init(bytes: try Armor.decode(armored))
    }

    public init(bytes: [UInt8]) throws {
        publicKey = try PublicKey(bytes: bytes)
        packets = try Packet.parse(bytes)
            .filter {
                $0.tag == Packet.Tag.secretKey.rawValue
                    || $0.tag == Packet.Tag.secretSubkey.rawValue
            }
            .compactMap { packet in
                do { return try SecretKeyPacket(body: packet.body) } catch PGPError.unsupported {
                    return nil
                }
            }
        guard packets.isEmpty == false else { throw PGPError.malformed("no secret key") }
    }

    /// Opens every secret part with the key's passphrase.
    public mutating func unlock(passphrase: String) throws {
        let bytes = Array(passphrase.utf8)
        for index in packets.indices { try packets[index].unlock(passphrase: bytes) }
    }

    public var primaryFingerprint: String { publicKey.primary.fingerprintHex }

    /// The secret part that signs: the primary key when it can, else a
    /// signing subkey.
    var signingKey: SecretKeyPacket? {
        packets.first { $0.publicKey.canSign && $0.isLocked == false }
    }
}

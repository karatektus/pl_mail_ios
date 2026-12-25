import CryptoKit
import Foundation
import Security

/// A CMS signature, checked (RFC 5652 §5): that the bytes are the ones the
/// certificate's key signed. Whose certificate it is, and whether anybody
/// vouches for it, is not judged here.
public struct CMSSignature: Sendable {
    public var isIntact: Bool
    /// The signer's certificate; nil when the message does not carry it.
    public var certificate: Certificate?
    /// The other certificates that came along.
    public var chain: [Certificate]
    /// What the signature carries inside it, for one that is not detached.
    public var content: [UInt8]?

    public init(
        isIntact: Bool, certificate: Certificate? = nil, chain: [Certificate] = [],
        content: [UInt8]? = nil
    ) {
        self.isIntact = isIntact
        self.certificate = certificate
        self.chain = chain
        self.content = content
    }

    /// Checks SignedData, over `content` for a detached signature.
    public static func check(
        _ der: [UInt8], over content: [UInt8]? = nil
    ) throws(CMSError) -> CMSSignature {
        let (kind, body) = try CMS.contentInfo(der)
        guard kind.isOID(OID.signedData) else { throw .malformed }
        let fields = try body.children()
        guard fields.count >= 4, fields[1].tag == DER.setTag, let signers = fields.last,
            signers.tag == DER.setTag
        else { throw .malformed }

        var inside: [UInt8]?
        let encapsulated = try fields[2].children()
        if encapsulated.count == 2 {
            inside = try encapsulated[1].children().first?.octets()
        }
        var certificates: [Certificate] = []
        for field in fields[3...] where field.tag == 0xA0 {
            certificates += try field.children().compactMap { try? Certificate(der: $0.definite()) }
        }
        guard let signer = try signers.children().first?.children(), signer.count >= 5 else {
            throw .malformed
        }
        guard let certificate = certificates.first(where: { $0.isNamed(by: signer[1]) }) else {
            return CMSSignature(isIntact: false, chain: certificates, content: inside)
        }
        return CMSSignature(
            isIntact: try isIntact(signer, content: content ?? inside, certificate: certificate),
            certificate: certificate, chain: certificates.filter { $0 != certificate },
            content: inside)
    }

    private static func isIntact(
        _ signer: [DERNode], content: [UInt8]?, certificate: Certificate
    ) throws(CMSError) -> Bool {
        guard let content, let digest = try Digest(signer[2].children().first) else { return false }
        var next = 3
        var signed = content
        if signer[3].tag == 0xA0 {
            // With attributes, the signature is over them, and one of them
            // is the content's digest.
            guard signer.count >= 6 else { return false }
            var claimed: [UInt8]?
            for attribute in try signer[3].children() {
                let parts = try attribute.children()
                if parts.count == 2, parts[0].isOID(OID.messageDigest) {
                    claimed = try parts[1].children().first?.octets()
                }
            }
            guard claimed == digest.of(content) else { return false }
            signed = [DER.setTag] + (try signer[3].definite()).dropFirst()
            next = 4
        }
        guard let algorithm = try signer[next].children().first, let key = certificate.publicKey,
            let scheme = digest.scheme(for: algorithm)
        else { return false }
        return SecKeyVerifySignature(
            key, scheme, Data(digest.of(signed)) as CFData,
            Data(try signer[next + 1].octets()) as CFData, nil)
    }

    /// A detached signature: RSA with SHA-256, with the time, what the signer
    /// can read, and the signer's certificate and chain inside.
    public static func sign(
        _ content: [UInt8], as identity: SMIMEIdentity, date: Date = .now
    ) throws(CMSError) -> [UInt8] {
        func attribute(_ kind: [UInt8], _ value: [UInt8]) -> [UInt8] {
            DER.sequence(DER.oid(kind), DER.set([value]))
        }
        // Strongest first, so a reply comes back in a cipher plMail opens.
        let readable = [OID.aes256CBC, OID.aes192CBC, OID.aes128CBC]
            .flatMap { DER.sequence(DER.oid($0)) }
        let attributes = DER.set([
            attribute(OID.contentType, DER.oid(OID.data)),
            attribute(OID.signingTime, DER.utcTime(date)),
            attribute(OID.messageDigest, DER.octets(Digest.sha256.of(content))),
            attribute(OID.capabilities, DER.value(DER.sequenceTag, readable)),
        ])
        guard let key = identity.privateKey,
            let signature = SecKeyCreateSignature(
                key, .rsaSignatureMessagePKCS1v15SHA256, Data(attributes) as CFData, nil)
        else { throw .unsupported }

        let sha256 = DER.sequence(DER.oid(OID.sha256), DER.null)
        let signer = DER.sequence(
            DER.integer(1), identity.certificate.issuerAndSerial, sha256,
            [0xA0] + attributes.dropFirst(),
            DER.sequence(DER.oid(OID.rsaEncryption), DER.null),
            DER.octets(Array(signature as Data)))
        let certificates = ([identity.certificate] + identity.chain).flatMap(\.der)
        return CMS.contentInfo(
            OID.signedData,
            DER.sequence(
                DER.integer(1), DER.set([sha256]), DER.sequence(DER.oid(OID.data)),
                DER.value(0xA0, certificates), DER.set([signer])))
    }
}

/// The hashes certificates and mail use.
enum Digest {
    case sha1, sha256, sha384, sha512

    init?(_ oid: DERNode?) {
        guard let oid else { return nil }
        if oid.isOID(OID.sha1) {
            self = .sha1
        } else if oid.isOID(OID.sha256) {
            self = .sha256
        } else if oid.isOID(OID.sha384) {
            self = .sha384
        } else if oid.isOID(OID.sha512) {
            self = .sha512
        } else {
            return nil
        }
    }

    var length: Int {
        switch self {
        case .sha1: 20
        case .sha256: 32
        case .sha384: 48
        case .sha512: 64
        }
    }

    func of(_ data: [UInt8]) -> [UInt8] {
        switch self {
        case .sha1: Array(Insecure.SHA1.hash(data: data))
        case .sha256: Array(SHA256.hash(data: data))
        case .sha384: Array(SHA384.hash(data: data))
        case .sha512: Array(SHA512.hash(data: data))
        }
    }

    /// How to check a signature over this digest, made with `algorithm`.
    func scheme(for algorithm: DERNode) -> SecKeyAlgorithm? {
        let kind = Array(algorithm.content)
        if kind == OID.rsaPSS {
            return switch self {
            case .sha1: .rsaSignatureDigestPSSSHA1
            case .sha256: .rsaSignatureDigestPSSSHA256
            case .sha384: .rsaSignatureDigestPSSSHA384
            case .sha512: .rsaSignatureDigestPSSSHA512
            }
        }
        if kind.starts(with: OID.rsaPrefix) {
            return switch self {
            case .sha1: .rsaSignatureDigestPKCS1v15SHA1
            case .sha256: .rsaSignatureDigestPKCS1v15SHA256
            case .sha384: .rsaSignatureDigestPKCS1v15SHA384
            case .sha512: .rsaSignatureDigestPKCS1v15SHA512
            }
        }
        if kind.starts(with: OID.ecdsaPrefix) {
            return switch self {
            case .sha1: .ecdsaSignatureDigestX962SHA1
            case .sha256: .ecdsaSignatureDigestX962SHA256
            case .sha384: .ecdsaSignatureDigestX962SHA384
            case .sha512: .ecdsaSignatureDigestX962SHA512
            }
        }
        return nil
    }
}

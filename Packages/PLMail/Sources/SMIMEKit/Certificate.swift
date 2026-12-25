import CryptoKit
import Foundation
import Security

/// Why CMS could not be read, opened or written.
public enum CMSError: Error, Equatable, Sendable {
    /// Not the structure it says it is.
    case malformed
    /// None of the keys opens it.
    case noKey
    /// A cipher or a kind of key this does not know.
    case unsupported
}

/// An X.509 certificate: its bytes, and the few things mail needs from it.
/// Whether anybody vouches for it is the server's question, never asked here.
public struct Certificate: Sendable, Hashable {
    public let der: [UInt8]
    /// Lower-case hex SHA-256 of the DER: what plMail names a certificate by.
    public let fingerprint: String
    /// The mail addresses it names, lower-case.
    public let addresses: [String]

    let issuer: [UInt8]
    let serial: [UInt8]
    let keyIdentifier: [UInt8]?

    public init(der: [UInt8]) throws(CMSError) {
        let parts = try DERNode(der).children()
        guard let body = parts.first else { throw .malformed }
        var fields = try body.children()
        // The version, left out of the oldest ones.
        if fields.first?.tag == 0xA0 { fields.removeFirst() }
        guard fields.count >= 6 else { throw .malformed }
        self.der = der
        fingerprint = SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
        serial = Array(fields[0].content)
        issuer = Array(fields[2].raw)

        var found = try Self.addresses(inName: fields[4])
        var identifier: [UInt8]?
        for wrapper in fields.dropFirst(6) where wrapper.tag == 0xA3 {
            for list in try wrapper.children() {
                for entry in try list.children() {
                    let pieces = try entry.children()
                    guard let kind = pieces.first, let value = pieces.last else { continue }
                    if kind.isOID(OID.subjectAlternativeName) {
                        for name in try DERNode(Array(value.content)).children()
                        where name.tag == 0x81 {
                            found.append(String(decoding: name.content, as: UTF8.self))
                        }
                    } else if kind.isOID(OID.subjectKeyIdentifier) {
                        identifier = Array(try DERNode(Array(value.content)).content)
                    }
                }
            }
        }
        keyIdentifier = identifier
        var seen: Set<String> = []
        addresses = found.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { $0.isEmpty == false && seen.insert($0).inserted }
    }

    /// Every certificate in a PEM bundle, in order; what is none is left out.
    public static func all(pem: String) -> [Certificate] {
        var result: [Certificate] = []
        var rest = Substring(pem)
        while let start = rest.range(of: "-----BEGIN CERTIFICATE-----"),
            let end = rest.range(
                of: "-----END CERTIFICATE-----", range: start.upperBound..<rest.endIndex)
        {
            let body = String(rest[start.upperBound..<end.lowerBound])
            if let data = Data(base64Encoded: body, options: .ignoreUnknownCharacters),
                let certificate = try? Certificate(der: Array(data))
            {
                result.append(certificate)
            }
            rest = rest[end.upperBound...]
        }
        return result
    }

    public var pem: String {
        let body = Data(der).base64EncodedString(options: [
            .lineLength64Characters, .endLineWithLineFeed,
        ])
        return "-----BEGIN CERTIFICATE-----\n\(body)\n-----END CERTIFICATE-----\n"
    }

    var publicKey: SecKey? {
        SecCertificateCreateWithData(nil, Data(der) as CFData).flatMap(SecCertificateCopyKey)
    }

    /// Its issuer and serial number, which is how CMS names a certificate.
    var issuerAndSerial: [UInt8] {
        DER.sequence(issuer, DER.value(DER.integerTag, serial))
    }

    /// Whether a CMS identifier, of either kind, means this certificate.
    func isNamed(by identifier: DERNode) -> Bool {
        if identifier.tag == DER.sequenceTag {
            guard let parts = try? identifier.children(), parts.count == 2 else { return false }
            return Array(parts[0].raw) == issuer && Array(parts[1].content) == serial
        }
        guard let keyIdentifier, let named = try? identifier.octets() else { return false }
        // Inside the signer's or recipient's context tag it may be wrapped
        // once more, or not.
        return named == keyIdentifier
    }

    private static func addresses(inName name: DERNode) throws(CMSError) -> [String] {
        var result: [String] = []
        for set in try name.children() {
            for attribute in try set.children() {
                let pieces = try attribute.children()
                if pieces.count == 2, pieces[0].isOID(OID.emailAddress) {
                    result.append(String(decoding: pieces[1].content, as: UTF8.self))
                }
            }
        }
        return result
    }
}

/// A certificate with its private key, ready to open and sign mail.
public struct SMIMEIdentity: Sendable {
    public let certificate: Certificate
    /// The authorities between it and a root, sent along with a signature.
    public let chain: [Certificate]
    private let key: [UInt8]

    /// - Parameters:
    ///   - certificate: PEM; the first certificate in it is used.
    ///   - chain: PEM, possibly empty.
    ///   - pkcs8: The private key, unencrypted. RSA only, as everywhere in
    ///     plMail.
    /// - Throws: `malformed` or `unsupported`.
    public init(certificate: String, chain: String, pkcs8: [UInt8]) throws(CMSError) {
        guard let own = Certificate.all(pem: certificate).first else { throw .malformed }
        let parts = try DERNode(pkcs8).children()
        guard parts.count >= 3, let algorithm = try parts[1].children().first else {
            throw .malformed
        }
        guard algorithm.isOID(OID.rsaEncryption) else { throw .unsupported }
        self.certificate = own
        self.chain = Certificate.all(pem: chain)
        key = try parts[2].octets()
        guard privateKey != nil else { throw .malformed }
    }

    var privateKey: SecKey? {
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPrivate,
        ]
        return SecKeyCreateWithData(Data(key) as CFData, attributes as CFDictionary, nil)
    }
}

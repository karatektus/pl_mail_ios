import Foundation

/// Just enough ASN.1 for certificates and CMS (X.690): reading BER, because
/// mail programs stream their messages with indefinite lengths, and writing
/// DER, because a signature is over exactly one encoding.
struct DERNode {
    /// The deepest nesting read. Nothing real comes near it, and without a
    /// limit a hostile message could exhaust the stack.
    static let maximumDepth = 40

    var tag: UInt8
    /// What is between the header and the end, as it arrived.
    var content: ArraySlice<UInt8>
    /// Header, content and end marker, as they arrived.
    var raw: ArraySlice<UInt8>
    private var depth: Int

    var isConstructed: Bool { tag & 0x20 != 0 }

    /// Reads one value from the start of `bytes`.
    init(_ bytes: [UInt8]) throws(CMSError) {
        var rest = bytes[...]
        self = try DERNode.next(in: &rest, depth: 0)
    }

    private init(
        tag: UInt8, content: ArraySlice<UInt8>, raw: ArraySlice<UInt8>, depth: Int
    ) {
        self.tag = tag
        self.content = content
        self.raw = raw
        self.depth = depth
    }

    private static func next(
        in rest: inout ArraySlice<UInt8>, depth: Int
    ) throws(CMSError) -> DERNode {
        guard depth <= maximumDepth else { throw .malformed }
        let whole = rest
        // Tag numbers above 30 take more bytes; neither format has any.
        guard let tag = rest.popFirst(), tag & 0x1F != 0x1F, let first = rest.popFirst() else {
            throw .malformed
        }
        if first == 0x80 {
            guard tag & 0x20 != 0 else { throw .malformed }
            let start = rest.startIndex
            while true {
                if rest.starts(with: [0, 0]) { break }
                _ = try next(in: &rest, depth: depth + 1)
            }
            let content = whole[start..<rest.startIndex]
            rest = rest.dropFirst(2)
            return DERNode(
                tag: tag, content: content, raw: whole[whole.startIndex..<rest.startIndex],
                depth: depth)
        }
        var length = Int(first)
        if first > 0x80 {
            let count = Int(first & 0x7F)
            guard count <= 4, rest.count >= count else { throw .malformed }
            length = rest.prefix(count).reduce(0) { $0 << 8 | Int($1) }
            rest = rest.dropFirst(count)
        }
        guard rest.count >= length else { throw .malformed }
        let content = rest.prefix(length)
        rest = rest.dropFirst(length)
        return DERNode(
            tag: tag, content: content, raw: whole[whole.startIndex..<rest.startIndex],
            depth: depth)
    }

    /// The values inside a constructed one.
    func children() throws(CMSError) -> [DERNode] {
        guard isConstructed else { throw .malformed }
        var rest = content
        var result: [DERNode] = []
        while rest.isEmpty == false {
            result.append(try DERNode.next(in: &rest, depth: depth + 1))
        }
        return result
    }

    /// An octet string's bytes, whose pieces a streaming writer splits up.
    func octets() throws(CMSError) -> [UInt8] {
        guard isConstructed else { return Array(content) }
        var result: [UInt8] = []
        for child in try children() { result += try child.octets() }
        return result
    }

    /// The same value with definite lengths throughout.
    func definite() throws(CMSError) -> [UInt8] {
        guard isConstructed else { return DER.value(tag, Array(content)) }
        var inner: [UInt8] = []
        for child in try children() { inner += try child.definite() }
        return DER.value(tag, inner)
    }

    func isOID(_ oid: [UInt8]) -> Bool { tag == DER.oidTag && Array(content) == oid }

    /// A short whole number, like a version or a salt's length.
    var smallInteger: Int? {
        guard tag == DER.integerTag, content.count <= 4 else { return nil }
        return content.reduce(0) { $0 << 8 | Int($1) }
    }
}

/// Writing DER.
enum DER {
    static let integerTag: UInt8 = 0x02
    static let octetsTag: UInt8 = 0x04
    static let oidTag: UInt8 = 0x06
    static let sequenceTag: UInt8 = 0x30
    static let setTag: UInt8 = 0x31

    static let null: [UInt8] = [0x05, 0x00]

    static func value(_ tag: UInt8, _ content: [UInt8]) -> [UInt8] {
        var length: [UInt8] = []
        if content.count < 0x80 {
            length = [UInt8(content.count)]
        } else {
            var count = content.count
            while count > 0 {
                length.insert(UInt8(count & 0xFF), at: 0)
                count >>= 8
            }
            length.insert(0x80 | UInt8(length.count), at: 0)
        }
        return [tag] + length + content
    }

    static func sequence(_ parts: [UInt8]...) -> [UInt8] {
        value(sequenceTag, parts.flatMap(\.self))
    }

    /// Sorted, as DER wants a set: a verifier encodes it again to check it.
    static func set(_ parts: [[UInt8]]) -> [UInt8] {
        value(setTag, parts.sorted { $0.lexicographicallyPrecedes($1) }.flatMap(\.self))
    }

    static func oid(_ content: [UInt8]) -> [UInt8] { value(oidTag, content) }

    static func octets(_ content: [UInt8]) -> [UInt8] { value(octetsTag, content) }

    static func integer(_ small: UInt8) -> [UInt8] { value(integerTag, [small]) }

    static func utcTime(_ date: Date) -> [UInt8] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyMMddHHmmss'Z'"
        return value(0x17, Array(formatter.string(from: date).utf8))
    }
}

/// Object identifiers, as the content bytes DER carries.
enum OID {
    private static let pkcs1: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01]
    private static let pkcs7: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x07]
    private static let pkcs9: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x09]
    private static let nist: [UInt8] = [0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04]

    static let data = pkcs7 + [1]
    static let signedData = pkcs7 + [2]
    static let envelopedData = pkcs7 + [3]
    static let authEnvelopedData = pkcs9 + [0x10, 1, 23]

    static let rsaEncryption = pkcs1 + [1]
    static let rsaOAEP = pkcs1 + [7]
    static let rsaPSS = pkcs1 + [10]
    static let rsaPrefix = pkcs1
    static let ecdsaPrefix: [UInt8] = [0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04]

    static let sha1: [UInt8] = [0x2B, 0x0E, 0x03, 0x02, 0x1A]
    static let sha256 = nist + [2, 1]
    static let sha384 = nist + [2, 2]
    static let sha512 = nist + [2, 3]

    static let aes128CBC = nist + [1, 2]
    static let aes192CBC = nist + [1, 22]
    static let aes256CBC = nist + [1, 42]
    static let aes128GCM = nist + [1, 6]
    static let aes192GCM = nist + [1, 26]
    static let aes256GCM = nist + [1, 46]
    static let tripleDES: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x03, 0x07]
    static let rc2: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x03, 0x02]

    static let emailAddress = pkcs9 + [1]
    static let contentType = pkcs9 + [3]
    static let messageDigest = pkcs9 + [4]
    static let signingTime = pkcs9 + [5]
    static let capabilities = pkcs9 + [15]

    static let subjectAlternativeName: [UInt8] = [0x55, 0x1D, 0x11]
    static let subjectKeyIdentifier: [UInt8] = [0x55, 0x1D, 0x0E]
}

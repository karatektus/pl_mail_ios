import Foundation
import JMAPKit

/// A JSContact card (RFC 9553) as the server holds it, read for the fields
/// the app shows. The raw object is kept: saving writes only the properties
/// the editor owns, so everything else on the card survives.
public struct ContactCard: Hashable, Sendable, Identifiable {
    public enum Label: String, Hashable, Sendable, CaseIterable {
        case home, work, mobile, other
    }

    public struct Entry: Hashable, Sendable {
        public var value: String
        public var label: Label

        public init(value: String, label: Label) {
            self.value = value
            self.label = label
        }
    }

    public struct PostalAddress: Hashable, Sendable {
        public var label: Label
        public var street: String
        public var locality: String
        public var postcode: String
        public var country: String

        public init(
            label: Label = .home, street: String = "", locality: String = "", postcode: String = "",
            country: String = ""
        ) {
            self.label = label
            self.street = street
            self.locality = locality
            self.postcode = postcode
            self.country = country
        }

        public var isEmpty: Bool {
            [street, locality, postcode, country].allSatisfy { $0.isEmpty }
        }

        public var formatted: String {
            [
                street, [postcode, locality].filter { $0.isEmpty == false }.joined(separator: " "),
                country,
            ]
            .filter { $0.isEmpty == false }.joined(separator: "\n")
        }
    }

    public let raw: [String: JSONValue]
    /// The account the card lives in.
    public let accountID: AccountID

    public init(raw: [String: JSONValue], accountID: AccountID) {
        self.raw = raw
        self.accountID = accountID
    }

    public var id: String { "\(accountID.rawValue)#\(cardID)" }
    public var cardID: String { raw["id"]?.stringValue ?? "" }
    public var addressBookID: String? {
        raw["addressBookIds"]?.objectValue?.first { $0.value == .bool(true) }?.key
    }

    private var components: [[String: JSONValue]] {
        raw["name"]?.objectValue?["components"]?.arrayValue?.compactMap(\.objectValue) ?? []
    }

    private func component(_ kind: String) -> String? {
        components.first { $0["kind"]?.stringValue == kind }?["value"]?.stringValue?.trimmed
    }

    public var fullName: String? { raw["name"]?.objectValue?["full"]?.stringValue?.trimmed }
    public var givenName: String? { component("given") }
    public var surname: String? { component("surname") }
    public var nickname: String? {
        Self.values(raw["nicknames"]).compactMap { $0["name"]?.stringValue?.trimmed }.first
    }
    public var company: String? {
        Self.values(raw["organizations"]).compactMap { $0["name"]?.stringValue?.trimmed }.first
    }
    public var jobTitle: String? {
        Self.values(raw["titles"]).compactMap { $0["name"]?.stringValue?.trimmed }.first
    }

    public var notes: String? {
        let joined = Self.values(raw["notes"]).compactMap { $0["note"]?.stringValue }.joined(
            separator: "\n\n")
        return joined.trimmed
    }

    public var emails: [Entry] {
        Self.preferred(raw["emails"]).compactMap { entry in
            entry["address"]?.stringValue?.trimmed.map {
                Entry(value: $0, label: Self.label(of: entry))
            }
        }
    }

    public var phones: [Entry] {
        Self.preferred(raw["phones"]).compactMap { entry in
            guard let number = entry["number"]?.stringValue?.trimmed else { return nil }
            let mobile = entry["features"]?.objectValue?["mobile"] == .bool(true)
            return Entry(value: number, label: mobile ? .mobile : Self.label(of: entry))
        }
    }

    public var addresses: [PostalAddress] {
        Self.preferred(raw["addresses"]).compactMap { entry in
            let parts = entry["components"]?.arrayValue?.compactMap(\.objectValue) ?? []
            func part(_ kinds: Set<String>) -> String {
                parts.filter { kinds.contains($0["kind"]?.stringValue ?? "") }
                    .compactMap { $0["value"]?.stringValue }.joined(separator: " ")
                    .trimmingCharacters(in: .whitespaces)
            }
            let address = PostalAddress(
                label: Self.label(of: entry),
                street: part(["name", "number", "building", "apartment"]),
                locality: part(["locality"]), postcode: part(["postcode"]),
                country: part(["country"]))
            return address.isEmpty ? nil : address
        }
    }

    /// The birthday as written on the card (`YYYY-MM-DD`, or `--MM-DD`
    /// without a year).
    public var birthday: String? {
        guard
            let entry = Self.values(raw["anniversaries"]).first(where: {
                $0["kind"]?.stringValue == "birth"
            })
        else { return nil }
        switch entry["date"] {
        case .string(let text): return text
        case .object(let date):
            guard let month = date["month"]?.intValue, let day = date["day"]?.intValue else {
                return nil
            }
            let year = date["year"]?.intValue.map { String(format: "%04d", $0) } ?? "-"
            return "\(year)-\(String(format: "%02d", month))-\(String(format: "%02d", day))"
        default: return nil
        }
    }

    /// A photo carried on the card as a `data:` URI.
    public var photo: Data? {
        guard
            let media = Self.values(raw["media"]).first(where: {
                $0["kind"]?.stringValue == "photo"
            }),
            let uri = media["uri"]?.stringValue, uri.hasPrefix("data:"),
            let comma = uri.firstIndex(of: ",")
        else { return nil }
        let header = uri[..<comma]
        let payload = String(uri[uri.index(after: comma)...])
        if header.hasSuffix(";base64") { return Data(base64Encoded: payload) }
        return payload.removingPercentEncoding.map { Data($0.utf8) }
    }

    public var displayName: String {
        fullName ?? [givenName, surname].compactMap { $0 }.joined(separator: " ").trimmed ?? emails
            .first?.value
            ?? company ?? ""
    }

    /// What the list sorts and sections by: the surname first when there is one.
    public var sortKey: String {
        (surname ?? givenName ?? displayName).folding(
            options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    public func matches(_ query: String) -> Bool {
        let term = query.trimmingCharacters(in: .whitespaces)
        guard term.isEmpty == false else { return true }
        let haystack =
            [displayName, nickname, company, jobTitle].compactMap { $0 } + emails.map(\.value)
        if haystack.contains(where: { $0.localizedCaseInsensitiveContains(term) }) { return true }
        let digits = term.filter(\.isNumber)
        return digits.count >= 3 && phones.contains { $0.value.filter(\.isNumber).contains(digits) }
    }

    // MARK: - Reading helpers

    static func values(_ value: JSONValue?) -> [[String: JSONValue]] {
        value?.objectValue?.keys.sorted().compactMap { value?.objectValue?[$0]?.objectValue } ?? []
    }

    /// Entries in their `pref` order (1 first), then by key.
    static func preferred(_ value: JSONValue?) -> [[String: JSONValue]] {
        guard let object = value?.objectValue else { return [] }
        return object.sorted { a, b in
            let pa = a.value.objectValue?["pref"]?.intValue ?? 101
            let pb = b.value.objectValue?["pref"]?.intValue ?? 101
            return pa != pb ? pa < pb : a.key < b.key
        }.compactMap(\.value.objectValue)
    }

    static func label(of entry: [String: JSONValue]) -> Label {
        let contexts = entry["contexts"]?.objectValue ?? [:]
        if contexts["work"] == .bool(true) { return .work }
        if contexts["private"] == .bool(true) { return .home }
        return .other
    }
}

extension String {
    fileprivate var trimmed: String? {
        let value = trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}

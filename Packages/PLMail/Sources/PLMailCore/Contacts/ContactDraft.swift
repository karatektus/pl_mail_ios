import Foundation
import JMAPKit

/// What the editor holds, and the card properties it writes. An update
/// replaces exactly these properties; the rest of the card is left alone.
public struct ContactDraft: Hashable, Sendable {
    public var givenName = ""
    public var surname = ""
    public var nickname = ""
    public var company = ""
    public var jobTitle = ""
    public var emails: [ContactCard.Entry] = []
    public var phones: [ContactCard.Entry] = []
    public var addresses: [ContactCard.PostalAddress] = []
    /// `YYYY-MM-DD`; empty for none.
    public var birthday = ""
    public var notes = ""

    public init() {}

    public init(_ card: ContactCard) {
        givenName = card.givenName ?? ""
        surname = card.surname ?? ""
        if givenName.isEmpty, surname.isEmpty, let full = card.fullName { givenName = full }
        nickname = card.nickname ?? ""
        company = card.company ?? ""
        jobTitle = card.jobTitle ?? ""
        emails = card.emails
        phones = card.phones
        addresses = card.addresses
        birthday = card.birthday.flatMap { $0.hasPrefix("-") ? nil : $0 } ?? ""
        notes = card.notes ?? ""
    }

    private static func clean(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Nothing that names or reaches anybody: not worth a card.
    public var isEmpty: Bool {
        [givenName, surname, nickname, company].allSatisfy { Self.clean($0).isEmpty }
            && emails.allSatisfy { Self.clean($0.value).isEmpty }
            && phones.allSatisfy { Self.clean($0.value).isEmpty }
    }

    /// The properties the editor owns, in JSContact.
    public var properties: [String: JSONValue] {
        var name: [JSONValue] = []
        if Self.clean(givenName).isEmpty == false {
            name.append(
                .object(["kind": .string("given"), "value": .string(Self.clean(givenName))]))
        }
        if Self.clean(surname).isEmpty == false {
            name.append(
                .object(["kind": .string("surname"), "value": .string(Self.clean(surname))]))
        }
        let full = [Self.clean(givenName), Self.clean(surname)].filter { $0.isEmpty == false }
            .joined(separator: " ")

        var out: [String: JSONValue] = [
            "name": name.isEmpty && full.isEmpty
                ? .null : .object(["components": .array(name), "full": .string(full)]),
            "nicknames": Self.single(nickname) { ["name": .string($0)] },
            "organizations": Self.single(company) { ["name": .string($0)] },
            "titles": Self.single(jobTitle) { ["name": .string($0), "kind": .string("title")] },
            "notes": Self.single(notes) { ["note": .string($0)] },
        ]

        out["emails"] = Self.map(
            emails.filter { Self.clean($0.value).isEmpty == false }, prefix: "e"
        ) { entry in
            var object: [String: JSONValue] = ["address": .string(Self.clean(entry.value))]
            if let contexts = Self.contexts(entry.label) { object["contexts"] = contexts }
            return object
        }
        out["phones"] = Self.map(
            phones.filter { Self.clean($0.value).isEmpty == false }, prefix: "p"
        ) { entry in
            var object: [String: JSONValue] = ["number": .string(Self.clean(entry.value))]
            if entry.label == .mobile {
                object["features"] = .object(["mobile": .bool(true)])
            } else if let contexts = Self.contexts(entry.label) {
                object["contexts"] = contexts
            }
            return object
        }
        out["addresses"] = Self.map(addresses.filter { $0.isEmpty == false }, prefix: "a") {
            address in
            var parts: [JSONValue] = []
            for (kind, value) in [
                ("name", address.street), ("postcode", address.postcode),
                ("locality", address.locality),
                ("country", address.country),
            ] where Self.clean(value).isEmpty == false {
                parts.append(.object(["kind": .string(kind), "value": .string(Self.clean(value))]))
            }
            var object: [String: JSONValue] = ["components": .array(parts)]
            if let contexts = Self.contexts(address.label) { object["contexts"] = contexts }
            return object
        }
        out["anniversaries"] = Self.birthdayJSON(Self.clean(birthday))
        return out
    }

    /// A new card in this address book.
    public func newCard(addressBookID: String) -> [String: JSONValue] {
        var card = properties.filter { $0.value != .null }
        card["@type"] = .string("Card")
        card["version"] = .string("1.0")
        card["kind"] = .string("individual")
        card["addressBookIds"] = .object([addressBookID: .bool(true)])
        return card
    }

    private static func single(_ text: String, _ make: (String) -> [String: JSONValue]) -> JSONValue
    {
        let value = clean(text)
        return value.isEmpty ? .null : .object(["1": .object(make(value))])
    }

    private static func map<T>(
        _ items: [T], prefix: String, _ make: (T) -> [String: JSONValue]
    ) -> JSONValue {
        guard items.isEmpty == false else { return .null }
        var object: [String: JSONValue] = [:]
        for (index, item) in items.enumerated() {
            var entry = make(item)
            entry["pref"] = .int(index + 1)
            object["\(prefix)\(index + 1)"] = .object(entry)
        }
        return .object(object)
    }

    private static func contexts(_ label: ContactCard.Label) -> JSONValue? {
        switch label {
        case .work: .object(["work": .bool(true)])
        case .home: .object(["private": .bool(true)])
        case .mobile, .other: nil
        }
    }

    private static func birthdayJSON(_ text: String) -> JSONValue {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return .null }
        return .object([
            "b": .object([
                "kind": .string("birth"),
                "date": .object([
                    "@type": .string("PartialDate"), "year": .int(parts[0]),
                    "month": .int(parts[1]),
                    "day": .int(parts[2]),
                ]),
            ])
        ])
    }
}

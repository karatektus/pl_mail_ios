import Foundation
import JMAPKit
import Observation

/// The user's contacts across every account that serves address books
/// (their own `local` account, shared mailboxes' accounts): read, written,
/// deleted, and their duplicates merged, as on the web (Android #117).
/// Nothing is cached: the list is read when the screen opens.
@MainActor
@Observable
public final class ContactBook {
    public struct Book: Hashable, Sendable, Identifiable {
        public var accountID: AccountID
        public var accountName: String
        public var addressBook: AddressBook
        public var id: String { "\(accountID.rawValue)#\(addressBook.id)" }
    }

    public struct Duplicate: Hashable, Sendable, Identifiable {
        public var cards: [ContactCard]
        public var reasons: [String]
        public var id: String { cards.map(\.id).joined(separator: "+") }
    }

    public private(set) var cards: [ContactCard] = []
    public private(set) var books: [Book] = []
    public private(set) var duplicates: [Duplicate] = []
    public private(set) var isLoading = false
    public private(set) var isAvailable = false
    public private(set) var failure: String?
    /// The last merge, for its undo.
    public private(set) var lastMerge: (accountID: AccountID, record: String, name: String)?

    @ObservationIgnored private let client: JMAPClient

    public init(client: JMAPClient) {
        self.client = client
    }

    /// The id the server gives plMail's own book, the one no sync stands
    /// behind.
    nonisolated static let localBook = "plmail"

    /// The book a new contact goes into: the default of the user's own.
    public var defaultBook: Book? { Self.destination(in: books) }

    /// Whether new contacts have nowhere to go until an address book that
    /// takes them is connected.
    public var needsSyncedBook: Bool {
        defaultBook == nil && books.contains { $0.addressBook.id == Self.localBook }
    }

    /// The default, or any other book that takes contacts.
    ///
    /// plMail's own counts only while it is the default. Told to save to
    /// synced address books alone (pl_mail#912), the server gives that to
    /// another book, or to none, and refuses new contacts in this one, whose
    /// `mayWrite` stays true because the contacts already there can be edited.
    nonisolated static func destination(in books: [Book]) -> Book? {
        let writable = books.filter(\.addressBook.myRights.mayWrite)

        return writable.first(where: \.addressBook.isDefault)
            ?? writable.first { $0.addressBook.id != localBook }
    }

    public func mayWrite(_ card: ContactCard) -> Bool {
        books.contains {
            $0.accountID == card.accountID && $0.addressBook.id == card.addressBookID
                && $0.addressBook.myRights.mayWrite
        }
    }

    public func bookName(of card: ContactCard) -> String? {
        books.first { $0.accountID == card.accountID && $0.addressBook.id == card.addressBookID }?
            .accountName
    }

    /// Whether this server has contacts at all.
    public func probeAvailability() async {
        guard let session = try? await client.session() else { return }
        isAvailable = session.accounts.values.contains { $0.accountCapabilities.contacts != nil }
    }

    public func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let session = try await client.session()
            let accounts = session.accounts
                .filter { $0.value.accountCapabilities.contacts != nil }
                .sorted {
                    $0.key.rawValue == "local"
                        ? true
                        : ($1.key.rawValue == "local" ? false : $0.key.rawValue < $1.key.rawValue)
                }
            isAvailable = accounts.isEmpty == false

            var loadedBooks: [Book] = []
            var loadedCards: [ContactCard] = []
            for (accountID, account) in accounts {
                var builder = RequestBuilder(session: session)
                let getBooks = builder.add(AddressBookGet(accountID: accountID))
                let query = builder.add(ContactCardQuery(accountID: accountID))
                let results = try await client.send(builder)
                let ids = try results.result(of: query).ids
                for book in try results.result(of: getBooks).list {
                    loadedBooks.append(
                        Book(accountID: accountID, accountName: account.name, addressBook: book))
                }
                for chunk in stride(from: 0, to: ids.count, by: 200).map({
                    Array(ids[$0..<min($0 + 200, ids.count)])
                }) {
                    var cardBuilder = RequestBuilder(session: session)
                    let get = cardBuilder.add(ContactCardGet(accountID: accountID, ids: chunk))
                    let list = try await client.send(cardBuilder).result(of: get).list
                    loadedCards += list.map { ContactCard(raw: $0, accountID: accountID) }
                }
            }
            books = loadedBooks
            cards = loadedCards.sorted {
                $0.sortKey.localizedStandardCompare($1.sortKey) == .orderedAscending
            }
            failure = nil
            await loadDuplicates(session: session)
        } catch {
            failure = String(localized: "Your contacts could not be loaded.", bundle: .module)
        }
    }

    private func loadDuplicates(session: Session) async {
        guard
            let own = books.first(where: { $0.accountID.rawValue == "local" })?.accountID
                ?? books.first?.accountID
        else { return }
        var builder = RequestBuilder(session: session)
        let call = builder.add(ContactDuplicates(accountID: own))
        guard let pairs = try? await client.send(builder).result(of: call).pairs else { return }
        let byID = Dictionary(
            uniqueKeysWithValues: cards.filter { $0.accountID == own }.map { ($0.cardID, $0) })
        duplicates = pairs.compactMap { pair in
            let found = pair.ids.compactMap { byID[$0] }
            return found.count >= 2 ? Duplicate(cards: found, reasons: pair.reasons) : nil
        }
    }

    /// Creates (`card` nil) or updates a contact; returns the saved card.
    @discardableResult
    public func save(_ draft: ContactDraft, editing card: ContactCard?) async throws -> ContactCard?
    {
        let session = try await client.session()
        var builder = RequestBuilder(session: session)
        let accountID: AccountID
        let set: CallHandle<ContactCardSet>
        if let card {
            accountID = card.accountID
            var patch = draft.properties
            // Other dates than the birthday stay as they were.
            if case .object(var kept) = card.raw["anniversaries"] ?? .null {
                kept = kept.filter { $0.value.objectValue?["kind"]?.stringValue != "birth" }
                if case .object(let birthday) = patch["anniversaries"] ?? .null {
                    kept.merge(birthday) { new, _ in new }
                }
                patch["anniversaries"] = kept.isEmpty ? .null : .object(kept)
            }
            set = builder.add(ContactCardSet(accountID: accountID, update: [card.cardID: patch]))
        } else {
            guard let book = defaultBook else { throw ContactFailure.noBook }
            accountID = book.accountID
            set = builder.add(
                ContactCardSet(
                    accountID: accountID,
                    create: ["new": draft.newCard(addressBookID: book.addressBook.id)]))
        }
        let result = try await client.send(builder).result(of: set)
        if let refusal = result.refusal {
            throw ContactFailure.refused(refusal.description ?? refusal.type)
        }
        let id = card?.cardID ?? result.created?["new"]?.id
        await load()
        return cards.first { $0.accountID == accountID && $0.cardID == id }
    }

    public func delete(_ card: ContactCard) async throws {
        var builder = RequestBuilder(session: try await client.session())
        let set = builder.add(ContactCardSet(accountID: card.accountID, destroy: [card.cardID]))
        if let refusal = try await client.send(builder).result(of: set).refusal {
            throw ContactFailure.refused(refusal.description ?? refusal.type)
        }
        cards.removeAll { $0.id == card.id }
        duplicates.removeAll { $0.cards.contains(card) }
    }

    /// Folds `others` into `keep`; the merge can be undone until the next.
    public func merge(keep: ContactCard, others: [ContactCard]) async throws {
        var builder = RequestBuilder(session: try await client.session())
        let call = builder.add(
            ContactMerge(accountID: keep.accountID, keep: keep.cardID, merge: others.map(\.cardID)))
        let record = try await client.send(builder).result(of: call).mergeRecordId
        lastMerge = (keep.accountID, record, keep.displayName)
        await load()
    }

    public func undoLastMerge() async throws {
        guard let lastMerge else { return }
        var builder = RequestBuilder(session: try await client.session())
        _ = builder.add(
            ContactMergeUndo(accountID: lastMerge.accountID, mergeRecordID: lastMerge.record))
        _ = try await client.send(builder)
        self.lastMerge = nil
        await load()
    }

    public func clearLastMerge() { lastMerge = nil }
}

public enum ContactFailure: Error, LocalizedError {
    case noBook
    case refused(String)

    public var errorDescription: String? {
        switch self {
        case .noBook: String(localized: "There is no address book to save into.", bundle: .module)
        case .refused(let reason): reason
        }
    }
}

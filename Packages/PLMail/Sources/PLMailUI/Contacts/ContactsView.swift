#if os(iOS)

public import PLMailCore

import SwiftUI
import UIKit

/// The user's contacts (Android #117): a searchable list over every address
/// book the server serves, a page per person, an editor, and the duplicates
/// the server found, to merge.
public struct ContactsView: View {
    let book: ContactBook

    @State private var search = ""
    @State private var isCreating = false
    @State private var failure: String?

    public init(book: ContactBook) {
        self.book = book
    }

    private var shown: [ContactCard] { book.cards.filter { $0.matches(search) } }

    /// Sections by first letter of the sort key; anything else under "#".
    private var sections: [(letter: String, cards: [ContactCard])] {
        let grouped = Dictionary(grouping: shown) { card -> String in
            guard let first = card.sortKey.first, first.isLetter else { return "#" }
            return String(first).uppercased()
        }
        return grouped.keys.sorted { a, b in a == "#" ? false : (b == "#" ? true : a < b) }
            .map { ($0, grouped[$0] ?? []) }
    }

    public var body: some View {
        List {
            if let message = failure ?? book.failure {
                Text(verbatim: message).font(.footnote).foregroundStyle(.secondary)
            }

            if book.duplicates.isEmpty == false, search.isEmpty {
                Section {
                    NavigationLink {
                        DuplicatesView(book: book)
                    } label: {
                        Label(
                            .ui("\(book.duplicates.count) possible duplicates"),
                            systemImage: "person.2.badge.gearshape")
                    }
                    .accessibilityIdentifier("contacts-duplicates")
                }
            }

            ForEach(sections, id: \.letter) { section in
                Section {
                    ForEach(section.cards) { card in
                        NavigationLink {
                            ContactDetailView(book: book, card: card)
                        } label: {
                            ContactRow(card: card)
                        }
                    }
                } header: {
                    Text(verbatim: section.letter)
                }
            }
        }
        .overlay {
            if book.isLoading, book.cards.isEmpty {
                ProgressView()
            } else if book.cards.isEmpty, book.isLoading == false {
                ContentUnavailableView(
                    .ui("No contacts"), systemImage: "person.crop.circle",
                    description: Text(
                        .ui("Contacts you add here or on the web appear on every device.")))
            } else if shown.isEmpty, search.isEmpty == false {
                ContentUnavailableView.search(text: search)
            }
        }
        .searchable(text: $search)
        .navigationTitle(Text(.ui("Contacts")))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(.ui("New contact"), systemImage: "plus") { isCreating = true }
                    // Open where a book has to be connected first: the form
                    // says so, which a dimmed button could not.
                    .disabled(book.defaultBook == nil && book.needsSyncedBook == false)
                    .accessibilityIdentifier("contacts-new")
            }
        }
        .sheet(isPresented: $isCreating) {
            NavigationStack {
                ContactEditorView(book: book, card: nil)
            }
        }
        .task { await book.load() }
        .refreshable { await book.load() }
        .safeAreaInset(edge: .bottom) {
            if let merge = book.lastMerge {
                HStack {
                    Text(.ui("Merged into \(merge.name)")).font(.subheadline)
                    Spacer()
                    Button(.ui("Undo")) {
                        Task {
                            do { try await book.undoLastMerge() } catch {
                                failure = error.localizedDescription
                            }
                        }
                    }
                    .accessibilityIdentifier("contacts-undo-merge")
                }
                .padding(12)
                .background(.regularMaterial, in: .rect(cornerRadius: 12))
                .padding(.horizontal, 16)
                .task {
                    try? await Task.sleep(for: .seconds(10))
                    book.clearLastMerge()
                }
            }
        }
    }
}

struct ContactRow: View {
    let card: ContactCard

    var body: some View {
        HStack(spacing: 12) {
            ContactAvatar(card: card, diameter: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(
                    card.displayName.isEmpty ? String(localized: .ui("No name")) : card.displayName)
                if let detail = card.company ?? card.emails.first?.value {
                    Text(verbatim: detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
    }
}

struct ContactAvatar: View {
    let card: ContactCard
    var diameter: CGFloat = 40

    var body: some View {
        if let data = card.photo, let image = UIImage(data: data) {
            Image(uiImage: image).resizable().scaledToFill()
                .frame(width: diameter, height: diameter).clipShape(.circle)
                .accessibilityHidden(true)
        } else {
            SenderAvatar(
                name: card.displayName, address: card.emails.first?.value, diameter: diameter)
        }
    }
}

/// One person: what the card says, with the ways to reach them.
struct ContactDetailView: View {
    let book: ContactBook
    let card: ContactCard

    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @State private var isEditing = false
    @State private var isConfirmingDelete = false
    @State private var failure: String?

    /// The card as it is now: an edit reloads the book.
    private var current: ContactCard { book.cards.first { $0.id == card.id } ?? card }

    var body: some View {
        let card = current
        List {
            Section {
                VStack(spacing: 8) {
                    ContactAvatar(card: card, diameter: 84)
                    Text(verbatim: card.displayName).font(.title2.weight(.semibold))
                        .multilineTextAlignment(.center)
                    if let line = [card.jobTitle, card.company].compactMap({ $0 }).joined(
                        separator: " · "
                    ).nilIfEmpty {
                        Text(verbatim: line).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }

            if card.emails.isEmpty == false {
                Section(.ui("Email")) {
                    ForEach(card.emails, id: \.value) { email in
                        Button {
                            if let request = Mailto.parse("mailto:\(email.value)") {
                                IntentRouter.shared.request(mailto: request)
                            }
                        } label: {
                            LabeledContent {
                                Text(verbatim: email.value)
                            } label: {
                                Text(ContactLabels.title(email.label))
                            }
                        }
                        .accessibilityHint(Text(.ui("Writes to this address")))
                    }
                }
            }

            if card.phones.isEmpty == false {
                Section(.ui("Phone")) {
                    ForEach(card.phones, id: \.value) { phone in
                        Button {
                            let digits = phone.value.filter { $0.isNumber || $0 == "+" }
                            if let url = URL(string: "tel:\(digits)") { openURL(url) }
                        } label: {
                            LabeledContent {
                                Text(verbatim: phone.value)
                            } label: {
                                Text(ContactLabels.title(phone.label))
                            }
                        }
                    }
                }
            }

            if card.addresses.isEmpty == false {
                Section(.ui("Address")) {
                    ForEach(card.addresses, id: \.self) { address in
                        LabeledContent {
                            Text(verbatim: address.formatted).multilineTextAlignment(.trailing)
                        } label: {
                            Text(ContactLabels.title(address.label))
                        }
                    }
                }
            }

            if let birthday = card.birthday {
                LabeledContent {
                    Text(verbatim: ContactLabels.date(birthday))
                } label: {
                    Text(.ui("Birthday"))
                }
            }

            if let notes = card.notes {
                Section(.ui("Notes")) { Text(verbatim: notes) }
            }

            if let source = book.bookName(of: card), book.books.count > 1 {
                Section {
                    LabeledContent {
                        Text(verbatim: source)
                    } label: {
                        Text(.ui("Address book"))
                    }
                }
            }

            if let failure {
                Text(verbatim: failure).foregroundStyle(.red)
            }

            if book.mayWrite(card) {
                Section {
                    Button(.ui("Delete contact"), role: .destructive) { isConfirmingDelete = true }
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if book.mayWrite(card) {
                ToolbarItem(placement: .primaryAction) {
                    Button(.ui("Edit")) { isEditing = true }.accessibilityIdentifier("contact-edit")
                }
            }
        }
        .sheet(isPresented: $isEditing) {
            NavigationStack { ContactEditorView(book: book, card: card) }
        }
        .confirmationDialog(
            .ui("Delete this contact?"), isPresented: $isConfirmingDelete, titleVisibility: .visible
        ) {
            Button(.ui("Delete contact"), role: .destructive) {
                Task {
                    do {
                        try await book.delete(card)
                        dismiss()
                    } catch {
                        failure = error.localizedDescription
                    }
                }
            }
        } message: {
            Text(.ui("It goes from every device and from the web."))
        }
    }
}

/// Writes a new contact or changes one.
struct ContactEditorView: View {
    let book: ContactBook
    let card: ContactCard?

    @Environment(\.dismiss) private var dismiss
    @State private var draft = ContactDraft()
    @State private var loaded = false
    @State private var isSaving = false
    @State private var failure: String?

    /// Whether a new contact has no book to go in.
    private var needsBook: Bool { card == nil && book.needsSyncedBook }

    var body: some View {
        Form {
            if needsBook {
                Section {
                    Label {
                        Text(
                            .ui(
                                "New contacts are only saved to synced address books, and none of yours takes them. Connect one on the web, or change this under Settings → Contacts."
                            ))
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                    .font(.footnote)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("contact-needs-book")
                }
            }

            Section {
                TextField(String(localized: .ui("First name")), text: $draft.givenName)
                    .textContentType(.givenName).accessibilityIdentifier("contact-given")
                TextField(String(localized: .ui("Last name")), text: $draft.surname)
                    .textContentType(.familyName).accessibilityIdentifier("contact-surname")
                TextField(String(localized: .ui("Nickname")), text: $draft.nickname)
                TextField(String(localized: .ui("Company")), text: $draft.company)
                    .textContentType(.organizationName)
                TextField(String(localized: .ui("Job title")), text: $draft.jobTitle)
                    .textContentType(.jobTitle)
            }

            Section(.ui("Email")) {
                ForEach(draft.emails.indices, id: \.self) { index in
                    entryRow(
                        $draft.emails[index], placeholder: String(localized: .ui("Email")),
                        labels: [.work, .home, .other]
                    )
                    .keyboardType(.emailAddress).textInputAutocapitalization(.never)
                    .accessibilityIdentifier("contact-email")
                }
                .onDelete { draft.emails.remove(atOffsets: $0) }
                Button(.ui("Add email"), systemImage: "plus") {
                    draft.emails.append(.init(value: "", label: .other))
                }
                .accessibilityIdentifier("contact-add-email")
            }

            Section(.ui("Phone")) {
                ForEach(draft.phones.indices, id: \.self) { index in
                    entryRow(
                        $draft.phones[index], placeholder: String(localized: .ui("Phone")),
                        labels: [.mobile, .work, .home, .other]
                    )
                    .keyboardType(.phonePad)
                }
                .onDelete { draft.phones.remove(atOffsets: $0) }
                Button(.ui("Add phone"), systemImage: "plus") {
                    draft.phones.append(.init(value: "", label: .mobile))
                }
            }

            Section(.ui("Address")) {
                ForEach(draft.addresses.indices, id: \.self) { index in
                    let address = $draft.addresses[index]
                    VStack {
                        Picker(String(localized: .ui("Label")), selection: address.label) {
                            ForEach([ContactCard.Label.home, .work, .other], id: \.self) {
                                Text(ContactLabels.title($0)).tag($0)
                            }
                        }
                        TextField(String(localized: .ui("Street")), text: address.street)
                        TextField(String(localized: .ui("Postcode")), text: address.postcode)
                        TextField(String(localized: .ui("City")), text: address.locality)
                        TextField(String(localized: .ui("Country")), text: address.country)
                    }
                }
                .onDelete { draft.addresses.remove(atOffsets: $0) }
                Button(.ui("Add address"), systemImage: "plus") {
                    draft.addresses.append(.init())
                }
            }

            Section {
                Toggle(String(localized: .ui("Birthday")), isOn: hasBirthday)
                if draft.birthday.isEmpty == false {
                    DatePicker(
                        String(localized: .ui("Birthday")), selection: birthdayDate,
                        displayedComponents: .date)
                }
            }

            Section(.ui("Notes")) {
                TextField(String(localized: .ui("Notes")), text: $draft.notes, axis: .vertical)
                    .lineLimit(3...8)
            }

            if let failure {
                Text(verbatim: failure).foregroundStyle(.red)
            }
        }
        .navigationTitle(card == nil ? Text(.ui("New contact")) : Text(.ui("Edit contact")))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button(.ui("Cancel")) { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button(.ui("Save")) { Task { await save() } }
                    .disabled(draft.isEmpty || isSaving || needsBook)
                    .accessibilityIdentifier("contact-save")
            }
        }
        .onAppear {
            guard loaded == false else { return }
            loaded = true
            if let card { draft = ContactDraft(card) }
        }
    }

    private func entryRow(
        _ entry: Binding<ContactCard.Entry>, placeholder: String, labels: [ContactCard.Label]
    ) -> some View {
        HStack {
            Menu {
                ForEach(labels, id: \.self) { label in
                    Button(ContactLabels.title(label)) { entry.wrappedValue.label = label }
                }
            } label: {
                Text(ContactLabels.title(entry.wrappedValue.label)).frame(
                    width: 64, alignment: .leading)
            }
            TextField(placeholder, text: entry.value)
        }
    }

    private static let dateFormat: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private var hasBirthday: Binding<Bool> {
        Binding(
            get: { draft.birthday.isEmpty == false },
            set: { on in draft.birthday = on ? Self.dateFormat.string(from: .now) : "" })
    }

    private var birthdayDate: Binding<Date> {
        Binding(
            get: { Self.dateFormat.date(from: draft.birthday) ?? .now },
            set: { draft.birthday = Self.dateFormat.string(from: $0) })
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        do {
            try await book.save(draft, editing: card)
            dismiss()
        } catch {
            failure = error.localizedDescription
        }
    }
}

/// The duplicates the server found among the user's own contacts.
struct DuplicatesView: View {
    let book: ContactBook

    @Environment(\.dismiss) private var dismiss
    @State private var failure: String?
    @State private var merging: String?

    var body: some View {
        List {
            if let failure { Text(verbatim: failure).foregroundStyle(.red) }
            ForEach(book.duplicates) { duplicate in
                Section {
                    ForEach(duplicate.cards) { card in
                        ContactRow(card: card)
                    }
                    Button(.ui("Merge")) {
                        Task { await merge(duplicate) }
                    }
                    .disabled(merging != nil)
                    .accessibilityIdentifier("duplicates-merge")
                } footer: {
                    Text(verbatim: duplicate.reasons.joined(separator: " · "))
                }
            }
        }
        .overlay {
            if book.duplicates.isEmpty {
                ContentUnavailableView(.ui("No duplicates"), systemImage: "checkmark.circle")
            }
        }
        .navigationTitle(Text(.ui("Duplicates")))
    }

    /// Keeps the fullest card: the one with the most ways to reach the person.
    private func merge(_ duplicate: ContactBook.Duplicate) async {
        let ranked = duplicate.cards.sorted {
            ($0.emails.count + $0.phones.count + $0.addresses.count)
                > ($1.emails.count + $1.phones.count + $1.addresses.count)
        }
        guard let keep = ranked.first else { return }
        merging = duplicate.id
        defer { merging = nil }
        do {
            try await book.merge(keep: keep, others: Array(ranked.dropFirst()))
            if book.duplicates.isEmpty { dismiss() }
        } catch {
            failure = error.localizedDescription
        }
    }
}

enum ContactLabels {
    static func title(_ label: ContactCard.Label) -> String {
        switch label {
        case .home: String(localized: .ui("Home"))
        case .work: String(localized: .ui("Work"))
        case .mobile: String(localized: .ui("Mobile"))
        case .other: String(localized: .ui("Other"))
        }
    }

    /// `YYYY-MM-DD` (or `--MM-DD`) in the user's own style.
    static func date(_ text: String) -> String {
        let parts = text.split(separator: "-", omittingEmptySubsequences: true).compactMap {
            Int($0)
        }
        var components = DateComponents()
        if parts.count == 3 {
            (components.year, components.month, components.day) = (parts[0], parts[1], parts[2])
        } else if parts.count == 2 {
            (components.month, components.day) = (parts[0], parts[1])
        }
        guard let date = Calendar(identifier: .gregorian).date(from: components) else {
            return text
        }
        return parts.count == 3
            ? date.formatted(date: .long, time: .omitted)
            : date.formatted(.dateTime.month(.wide).day())
    }
}

extension String {
    fileprivate var nilIfEmpty: String? { isEmpty ? nil : self }
}

#endif

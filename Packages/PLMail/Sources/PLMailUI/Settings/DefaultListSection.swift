#if os(iOS)

import JMAPKit
import PLMailCore
import SwiftUI

/// What the settings of one address's default Bcc or Reply-To say while they
/// are being changed.
struct DefaultListDraft: Equatable {
    enum Source: Hashable { case account, none, own }

    /// The account's list, where the address follows it: the only case in
    /// which the server says what that list is.
    let accountList: [EmailAddress]?
    var source: Source
    var own: [EmailAddress]
    /// An address not yet added. Here rather than in the view, so that Save
    /// takes it along instead of dropping it without a word.
    var typed = ""
    private(set) var refused: String?

    private let originalSource: Source
    private let originalOwn: [EmailAddress]

    init(inherited: Bool?, addresses: [EmailAddress]) {
        accountList = inherited == true ? addresses : nil
        // An own list starts from the one in force, as on the web.
        own = addresses
        source = inherited != false ? .account : addresses.isEmpty ? .none : .own
        originalSource = source
        originalOwn = addresses
    }

    /// What to tell the server; nil when nothing changed.
    var change: IdentitySet.DefaultList? {
        guard isTyping == false else { return nil }
        guard source != originalSource || (source == .own && own != originalOwn) else {
            return nil
        }

        return switch source {
        case .account: .account
        case .none: .own([])
        case .own: .own(own)
        }
    }

    var hasChanges: Bool { isTyping || change != nil }

    private var isTyping: Bool {
        source == .own && typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    /// Moves what is typed into the list.
    ///
    /// - Returns: false when it is not an address, which ``refused`` then names.
    @discardableResult
    mutating func addTyped() -> Bool {
        refused = nil

        guard isTyping else { return true }

        guard let address = RecipientParsing.parse(typed) else {
            refused = typed

            return false
        }

        typed = ""

        let known = own.contains {
            $0.email.caseInsensitiveCompare(address.email) == .orderedSame
        }
        if known == false { own.append(address) }

        return true
    }
}

/// Whether an address follows the account's default list, has none, or has
/// one of its own, and that list.
struct DefaultListSection: View {
    let title: LocalizedStringResource
    let hint: LocalizedStringResource
    let none: LocalizedStringResource
    @Binding var draft: DefaultListDraft

    /// The server keeps no more; a longer list is refused whole.
    private static let limit = 10

    var body: some View {
        Section {
            Picker(selection: $draft.source) {
                Text(.ui("Same as the account")).tag(DefaultListDraft.Source.account)
                Text(none).tag(DefaultListDraft.Source.none)
                Text(.ui("Its own list")).tag(DefaultListDraft.Source.own)
            } label: {
                Text(title)
            }
            .pickerStyle(.navigationLink)

            if draft.source == .account, let list = draft.accountList, list.isEmpty == false {
                Text(verbatim: list.map(\.email).joined(separator: ", "))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if draft.source == .own {
                ForEach(draft.own, id: \.email) { address in
                    HStack {
                        Text(verbatim: address.email)
                        Spacer()
                        Button(.ui("Remove"), systemImage: "minus.circle") {
                            draft.own.removeAll { $0.email == address.email }
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                    }
                }

                if draft.own.count < Self.limit {
                    TextField(.ui("Add an address…"), text: $draft.typed)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit { draft.addTyped() }
                }

                if let refused = draft.refused {
                    Text(.ui("\(refused) is not an address."))
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
        } footer: {
            Text(hint)
        }
    }
}

#endif

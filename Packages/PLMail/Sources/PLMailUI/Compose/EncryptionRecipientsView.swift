#if os(iOS)

import JMAPKit
import PLMailCore
import SwiftUI

/// The lock's panel (#7, pl_mail#703): the message's switch, and for each
/// recipient whether their mail is always, never or automatically
/// encrypted, kept for future mail too. On needs a key, so a recipient
/// without one can only be told so.
struct EncryptionRecipientsView: View {
    @Bindable var model: ComposeModel

    @Environment(\.dismiss) private var dismiss
    @State private var failed: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(.ui("This message"), selection: $model.encryptionMode) {
                        Text(.ui("Auto")).tag(EncryptionMode.auto)
                        Text(.ui("On")).tag(EncryptionMode.on)
                        Text(.ui("Off")).tag(EncryptionMode.off)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("encryption-mode")
                } footer: {
                    EncryptionNote(plan: model.encryptionPlan, offered: model.offersEncryption)
                }

                // Encrypted mail is always signed, so there is nothing to
                // choose then.
                if model.offersSigning, model.encryptionPlan.encrypt == false {
                    Section {
                        Picker(.ui("Sign"), selection: $model.signingMode) {
                            Text(.ui("Auto")).tag(EncryptionMode.auto)
                            Text(.ui("On")).tag(EncryptionMode.on)
                            Text(.ui("Off")).tag(EncryptionMode.off)
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("signing-mode")
                    } header: {
                        Text(.ui("Sign"))
                    } footer: {
                        Text(.ui("Shows that the message is from you and unchanged."))
                    }
                }

                if model.recipientEmails.isEmpty == false {
                    Section {
                        ForEach(model.recipientEmails, id: \.self) { email in
                            row(email)
                        }
                    } header: {
                        Text(.ui("Encryption for these addresses"))
                    } footer: {
                        Text(
                            .ui(
                                "Kept for future mail too. Auto encrypts whenever plMail has a key."
                            ))
                    }
                }
            }
            .navigationTitle(Text(.ui("Encryption")))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(.ui("Done")) { dismiss() }
                }
            }
            .alert(
                Text(.ui("Couldn't save that")),
                isPresented: .init(get: { failed != nil }, set: { if $0 == false { failed = nil } })
            ) {
                Button(.ui("OK"), role: .cancel) {}
            } message: {
                Text(failed ?? "")
            }
        }
    }

    @ViewBuilder
    private func row(_ email: String) -> some View {
        let info = model.recipientKeys[email]
        VStack(alignment: .leading, spacing: 8) {
            Text(email)
                .lineLimit(1)
                .truncationMode(.middle)
            if info?.key != nil || info?.smime != nil || info?.own == true {
                Picker(.ui("Encryption for \(email)"), selection: rule(for: email)) {
                    Text(.ui("On")).tag(RecipientEncryption.always)
                    Text(.ui("Off")).tag(RecipientEncryption.never)
                    Text(.ui("Auto")).tag(RecipientEncryption.auto)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            } else if info == nil {
                Text(.ui("Looking for a key…"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Label(
                    .ui("No key for this address, so it can't be encrypted."),
                    systemImage: "key.slash"
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("encryption-row-\(email)")
    }

    private func rule(for email: String) -> Binding<RecipientEncryption> {
        Binding {
            RecipientEncryption(rawValue: model.recipientKeys[email]?.encrypt ?? "auto") ?? .auto
        } set: { rule in
            Task {
                if await model.setEncryption(rule, for: email) == false {
                    failed = String(
                        localized: .ui("The server didn't keep that choice. Try again."))
                }
            }
        }
    }
}

/// One line on what this message will be, under the recipients.
struct EncryptionNote: View {
    let plan: EncryptionPlan
    let offered: Bool

    private static func list(_ emails: [String]) -> String {
        emails.joined(separator: ", ")
    }

    var body: some View {
        if let blocked = plan.blocked {
            Label {
                switch blocked {
                case .missing(let emails):
                    Text(
                        .ui(
                            "No key for \(Self.list(emails)). Remove them, or switch encryption off."
                        ))
                case .partial(let emails):
                    Text(
                        .ui(
                            "Can't send this unencrypted, and there's no key for \(Self.list(emails))."
                        ))
                case .noMailboxKey:
                    Text(
                        .ui(
                            "Nobody has handed you this shared mailbox's key yet. Switch encryption off, or ask an administrator or the mailbox's owner."
                        ))
                case .noOwnKey:
                    Text(
                        .ui(
                            "Your From address has no key to sign with. Choose another, or switch encryption off."
                        ))
                }
            } icon: {
                Image(systemName: "exclamationmark.lock")
            }
            .foregroundStyle(.orange)
            .accessibilityIdentifier("encryption-note")
        } else if plan.encrypt {
            Label(
                plan.scheme == .smime
                    ? .ui("End-to-end encrypted and signed, with S/MIME.")
                    : .ui("End-to-end encrypted and signed."), systemImage: "lock.fill"
            )
            .foregroundStyle(.green)
            .accessibilityIdentifier("encryption-note")
        } else if plan.partial.isEmpty == false {
            // Says who keeps it from being encrypted, which matters more than
            // that it is signed.
            Label(
                .ui("Goes unencrypted: no key for \(Self.list(plan.partial))."),
                systemImage: "lock.open"
            )
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("encryption-note")
        } else if plan.sign {
            Label(
                plan.scheme == .smime
                    ? .ui("Signed with S/MIME, not encrypted.") : .ui("Signed, not encrypted."),
                systemImage: "signature"
            )
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("encryption-note")
        }
    }
}

#endif

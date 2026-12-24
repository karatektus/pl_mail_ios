#if os(iOS)

import PLMailCore
import SwiftUI

/// Asks once for the secret that opens the user's keys, then keeps them in
/// this device's Keychain (pl_mail#28). The plMail password, or the
/// encryption passphrase on an account that signs in through a single
/// sign-on provider.
struct UnlockKeysView: View {
    let encryption: EncryptionService
    var onUnlocked: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @State private var secret = ""
    @State private var isWorking = false
    @State private var isWrong = false
    @FocusState private var isFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField(fieldTitle, text: $secret)
                        .textContentType(.password)
                        .focused($isFocused)
                        .submitLabel(.go)
                        .onSubmit(unlock)
                        .accessibilityIdentifier("unlock-secret")
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        if isWrong {
                            Text(.ui("That doesn't open your keys. Try again."))
                                .foregroundStyle(.red)
                        }
                        Text(explanation)
                    }
                }
            }
            .navigationTitle(Text(.ui("Unlock your keys")))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(.ui("Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isWorking {
                        ProgressView()
                    } else {
                        Button(.ui("Unlock"), action: unlock)
                            .disabled(secret.isEmpty)
                    }
                }
            }
            .task {
                if encryption.state == .unknown { await encryption.refresh() }
                isFocused = true
            }
        }
    }

    private var isPassphrase: Bool {
        if case .locked(root: "passphrase") = encryption.state { return true }
        return false
    }

    private var fieldTitle: LocalizedStringResource {
        isPassphrase ? .ui("Encryption passphrase") : .ui("plMail password")
    }

    private var explanation: LocalizedStringResource {
        isPassphrase
            ? .ui(
                "The passphrase you chose when you set up encryption. Your keys stay on this device; the passphrase is not kept."
            )
            : .ui(
                "The password you sign in to plMail with on the web. Your keys stay on this device; the password is not kept."
            )
    }

    private func unlock() {
        guard secret.isEmpty == false, isWorking == false else { return }
        isWorking = true
        isWrong = false
        Task {
            let opened = await encryption.unlock(secret: secret)
            isWorking = false
            if opened {
                secret = ""
                onUnlocked()
                dismiss()
            } else {
                isWrong = true
                secret = ""
                isFocused = true
            }
        }
    }
}

/// Settings → End-to-end encryption: whether this device holds the keys,
/// which addresses they cover, and taking them off again.
struct EncryptionSettingsView: View {
    let encryption: EncryptionService

    @State private var isUnlocking = false
    @State private var isConfirmingForget = false

    var body: some View {
        List {
            Section {
                LabeledContent {
                    Text(stateTitle)
                } label: {
                    Label(.ui("This device"), systemImage: "iphone")
                }
                .accessibilityIdentifier("encryption-state")

                switch encryption.state {
                case .locked:
                    Button(.ui("Unlock keys…")) { isUnlocking = true }
                case .unlocked:
                    Button(.ui("Remove keys from this device"), role: .destructive) {
                        isConfirmingForget = true
                    }
                default:
                    EmptyView()
                }
            } footer: {
                Text(footer)
            }

            if encryption.addressKeys.isEmpty == false {
                Section {
                    ForEach(encryption.addressKeys, id: \.fingerprint) { key in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(key.addresses.map(\.email).joined(separator: ", "))
                            Text(Self.grouped(key.fingerprint))
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                            if key.isActive == false {
                                Text(.ui("Retired: opens older mail"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                } header: {
                    Text(.ui("Keys"))
                }
            }

            if encryption.state == .unlocked { certificates }
        }
        .navigationTitle(Text(.ui("End-to-end encryption")))
        .task { await encryption.refresh() }
        .refreshable { await encryption.refresh() }
        .sheet(isPresented: $isUnlocking) {
            UnlockKeysView(encryption: encryption)
        }
        .confirmationDialog(
            Text(.ui("Remove keys from this device?")), isPresented: $isConfirmingForget,
            titleVisibility: .visible
        ) {
            Button(.ui("Remove keys"), role: .destructive) { encryption.forget() }
        } message: {
            Text(
                .ui(
                    "Encrypted mail can't be read here until you unlock again. Your keys stay safe on the server."
                ))
        }
    }

    /// Listed only: a certificate is imported, exported and removed in the
    /// web app.
    private var certificates: some View {
        Section {
            ForEach(encryption.certificates, id: \.fingerprint) { certificate in
                VStack(alignment: .leading, spacing: 4) {
                    Text(certificate.addresses.joined(separator: ", "))
                    if let issuer = certificate.issuer, issuer.isEmpty == false {
                        Text(.ui("Issued by \(issuer)"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if certificate.isExpired() {
                        Text(.ui("Expired: opens older mail"))
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else if certificate.isActive == false {
                        Text(.ui("Retired: opens older mail"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if let until = certificate.notAfter {
                        Text(
                            .ui(
                                "Valid until \(until.formatted(.dateTime.day().month(.wide).year()))"
                            )
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        } header: {
            Text(.ui("S/MIME certificates"))
        } footer: {
            encryption.certificates.isEmpty
                ? Text(.ui("None yet. Import one in plMail on the web, in Settings → Encryption."))
                : Text(.ui("Import, export and remove them in plMail on the web."))
        }
    }

    private var stateTitle: LocalizedStringResource {
        switch encryption.state {
        case .unknown: .ui("Checking…")
        case .unavailable: .ui("Not offered by this server")
        case .notSetUp: .ui("Not set up")
        case .locked: .ui("Locked")
        case .unlocked: .ui("Unlocked")
        }
    }

    private var footer: LocalizedStringResource {
        switch encryption.state {
        case .notSetUp:
            .ui("Sign in to plMail on the web once: it makes your keys. Then unlock them here.")
        case .locked:
            .ui(
                "Your keys are on the server, sealed with your password. Unlock them once to read and send encrypted mail on this device."
            )
        case .unlocked:
            .ui(
                "Encrypted mail opens on this device. The keys are kept in its Keychain and never leave it."
            )
        default:
            .ui("Mail only you and the people you write to can read.")
        }
    }

    /// `ABCD EF01 …`, as fingerprints are read out.
    private static func grouped(_ fingerprint: String) -> String {
        stride(from: 0, to: fingerprint.count, by: 4).map { start in
            let begin = fingerprint.index(fingerprint.startIndex, offsetBy: start)
            let end =
                fingerprint.index(begin, offsetBy: 4, limitedBy: fingerprint.endIndex)
                ?? fingerprint.endIndex
            return String(fingerprint[begin..<end])
        }.joined(separator: " ")
    }
}

#endif

#if os(iOS)

public import PLMailCore

import SwiftUI

/// Settings.
///
/// One screen with one job each below it, rather than the single flat list
/// this used to be — which mixed the server's address, the identities it
/// serves and a destructive sign-out button into the same scroll, and had
/// nowhere to put anything that was not about the server.
///
/// The grouping is by *whose* setting it is, which is the distinction that
/// matters on a self-hosted app: the server's mailboxes and addresses are
/// changed on the server and only shown here, while appearance and image
/// blocking are this device's alone and are the only things this screen can
/// actually change. Mixing the two is what makes people go looking for an Add
/// Account button that cannot exist.
public struct SettingsView: View {
    let connection: ServerConnection
    let sync: MailSyncService
    let store: SyncStore
    let onSignOut: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var isConfirmingSignOut = false
    /// Search over every setting the server describes (pl_mail#1030).
    @State private var query = ""
    @State private var appearance = AppearancePreference.shared
    /// The app's own, handed down from the composition root.
    ///
    /// Nil outside one — a preview, or a test host — which is why there is a
    /// fallback rather than a force unwrap.
    @Environment(\.appearanceSettings) private var injectedAppearanceSettings
    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    private var palette: ThemePalette { theme.palette(for: colorScheme) }

    /// The fallback, for a tree with no composition root above it.
    ///
    /// **Built on ``MailSyncService/jmapClient``, never on
    /// `connection.makeClient()`.** This screen used to mint its own client
    /// because `MailSyncService.client` is private; a second client shares
    /// nothing but the credential, so it single-flights its own session fetch
    /// and carries its own `RequestGate` — a concurrency limit that has no idea
    /// how many requests the other client already has in flight. Against a
    /// server whose PHP worker pool is small that is the difference between a
    /// gate and a suggestion, and it is exactly what one shared client exists
    /// to prevent.
    @State private var ownAppearanceSettings: AppearanceSettings

    /// The injected one where there is one, so the picker writes to the same
    /// object the root paints from and the two cannot disagree about what the
    /// server holds.
    private var appearanceSettings: AppearanceSettings {
        injectedAppearanceSettings ?? ownAppearanceSettings
    }

    public init(
        connection: ServerConnection,
        sync: MailSyncService,
        store: SyncStore,
        onSignOut: @escaping () -> Void
    ) {
        self.connection = connection
        self.sync = sync
        self.store = store
        self.onSignOut = onSignOut
        _ownAppearanceSettings = State(
            wrappedValue: AppearanceSettings(client: sync.jmapClient))
    }

    /// How an open conversation is drawn (pl_mail#976), on a server too old
    /// to keep it.
    @AppStorage(ConversationOrder.storageKey) private var newestFirst = false

    public var body: some View {
        NavigationStack {
            List {
                if query.isEmpty == false, sync.settingsCatalogue.isAvailable {
                    CatalogueSearchResults(
                        catalogue: sync.settingsCatalogue, query: query, nativeScreen: nativeScreen)
                } else {
                    sections
                }
            }
            .searchable(text: $query, prompt: Text(.ui("Search settings")))
            .themedFormSurface(palette)
            .navigationTitle(Text(.ui("Settings")))
            .task {
                await sync.preferences.refresh()
                await sync.settingsCatalogue.refresh()
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(.ui("Done")) { dismiss() }
                }
            }
            // Confirmed rather than immediate. It used to fire on the first
            // tap, and it throws away a credential that can only be replaced
            // by walking to a browser and issuing a new app password.
            .confirmationDialog(
                .ui("Sign out of \(connection.host)?"),
                isPresented: $isConfirmingSignOut,
                titleVisibility: .visible
            ) {
                Button(.ui("Sign out"), role: .destructive) {
                    onSignOut()
                    dismiss()
                }
                Button(.ui("Cancel"), role: .cancel) {}
            } message: {
                Text(
                    .ui(
                        "Mail on this device is deleted. Nothing on your server changes, and you can pair again with a new app password."
                    ))
            }
        }
        // **On the stack, not on the list.** Settings is seven screens deep in
        // places — Accounts, Appearance, Notifications, Remote images,
        // Identities, Diagnostics, the push log — and every one of them is a
        // `List` that would otherwise come up in the system's grey while the
        // mail behind it is Paper. Both of these reach a pushed destination
        // through the environment, so the stack is the one place they have to
        // be said.
        .themedFormSurface(palette)
        .listRowBackground(palette.surface.color)
    }

    /// The editors this app has for the catalogue's links; the rest open on
    /// the web.
    private func nativeScreen(_ screen: String) -> AnyView? {
        switch screen {
        case "accounts": AnyView(AccountsView(connection: connection, sync: sync, store: store))
        case "aliases": AnyView(IdentitiesView(sync: sync, store: store))
        case "unifiedInboxes", "inboxTabs": AnyView(InboxesAndTabsView(sync: sync))
        case "filters": AnyView(FiltersView(sync: sync))
        case "templates": AnyView(TemplatesView(sync: sync))
        case "encryptionKeys", "contactKeys", "smime":
            AnyView(EncryptionSettingsView(encryption: sync.encryption))
        case "remoteImages": AnyView(RemoteImagesView(trusted: sync.trustedSenders))
        case "notificationRules": AnyView(NotificationsView(sync: sync))
        case "appearance":
            AnyView(AppearanceView(preference: appearance, settings: appearanceSettings))
        default: nil
        }
    }

    @ViewBuilder
    private var sections: some View {
        Group {
            Section {
                NavigationLink {
                    AccountsView(connection: connection, sync: sync, store: store)
                } label: {
                    // The server is the heading, and the mailbox count is
                    // the thing people come here to check. Both on the row
                    // rather than a bare "Accounts", so the common case —
                    // "is my work mail still connected?" — is answered
                    // without a tap.
                    LabeledContent {
                        Text(accountCount)
                    } label: {
                        Label(.ui("Accounts"), systemImage: "person.crop.circle")
                    }
                }

                NavigationLink {
                    IdentitiesView(sync: sync, store: store)
                } label: {
                    Label(.ui("Sending addresses"), systemImage: "at")
                }

                // Under the catalogue's areas where the server has
                // them, with everything else the web sets.
                if sync.settingsCatalogue.isAvailable == false {
                    NavigationLink {
                        InboxesAndTabsView(sync: sync)
                    } label: {
                        Label(.ui("Inboxes and tabs"), systemImage: "tray.2")
                    }
                    .accessibilityIdentifier("settings-inboxes")

                    NavigationLink {
                        FiltersView(sync: sync)
                    } label: {
                        Label(.ui("Filters"), systemImage: "line.3.horizontal.decrease")
                    }
                    .accessibilityIdentifier("settings-filters")

                    NavigationLink {
                        TemplatesView(sync: sync)
                    } label: {
                        Label(.ui("Templates"), systemImage: "doc.text")
                    }

                    NavigationLink {
                        EncryptionSettingsView(encryption: sync.encryption)
                    } label: {
                        Label(.ui("End-to-end encryption"), systemImage: "lock")
                    }
                }
            } header: {
                Text(.ui("Mail"))
            }

            Section {
                NavigationLink {
                    AppearanceView(preference: appearance, settings: appearanceSettings)
                } label: {
                    LabeledContent {
                        Text(appearance.choice.title)
                    } label: {
                        Label(.ui("Appearance"), systemImage: "circle.lefthalf.filled")
                    }
                }

                NavigationLink {
                    NotificationsView(sync: sync)
                } label: {
                    Label(.ui("Notifications"), systemImage: "bell")
                }

                NavigationLink {
                    RemoteImagesView(trusted: sync.trustedSenders)
                } label: {
                    Label(.ui("Remote images"), systemImage: "photo")
                }

                // A server without Preferences keeps the order on
                // this device; otherwise it is under Reading and lists.
                if sync.preferences.isAvailable == false {
                    Picker(selection: $newestFirst) {
                        Text(.ui("Oldest first")).tag(false)
                        Text(.ui("Newest first")).tag(true)
                    } label: {
                        Label(.ui("Conversation order"), systemImage: "arrow.up.arrow.down")
                    }
                }
            } header: {
                Text(.ui("This device"))
            }

            CatalogueAreasSection(catalogue: sync.settingsCatalogue, nativeScreen: nativeScreen)

            Section {
                NavigationLink {
                    ServerDiagnosticsView(
                        connection: connection, sync: sync, store: store)
                } label: {
                    LabeledContent {
                        // The one place a summary earns its space: a
                        // failing account is exactly what this screen is
                        // for, and burying it one tap down means it is
                        // found by people who already suspected.
                        if sync.degradedAccounts.isEmpty == false {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(ActionTint.spam)
                        }
                    } label: {
                        Label(.ui("Diagnostics"), systemImage: "stethoscope")
                    }
                }
            } footer: {
                Text(
                    .ui(
                        "Last sync, sync cursors and your server's limits. Worth a look before filing a bug."
                    ))
            }

            Section {
                Button(.ui("Sign out"), role: .destructive) {
                    isConfirmingSignOut = true
                }
            } footer: {
                Text(
                    .ui(
                        "Removes the app password from this device and deletes cached mail."
                    ))
            }
        }
    }

    private var accountCount: String {
        sync.accounts.count.formatted()
    }
}

#endif

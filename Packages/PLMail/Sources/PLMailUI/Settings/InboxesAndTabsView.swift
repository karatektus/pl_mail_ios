#if os(iOS)

public import PLMailCore

import JMAPKit
import SwiftUI

/// Settings → Inboxes and tabs (pl_mail#1124): the web's three cards on one
/// screen. Inboxes and tabs are reordered with Edit, removed with a swipe, and
/// every change goes to the server as it is made; what the server refuses is
/// shown under the list in its own words.
struct InboxesAndTabsView: View {
    let sync: MailSyncService

    @State private var newTabName = ""
    @State private var isNamingTab = false

    private var settings: InboxSettings { sync.inboxSettings }
    private var preferences: ServerPreferences { sync.preferences }

    var body: some View {
        List {
            if settings.hasInboxes { inboxSection }
            if settings.hasTabs { tabSection }
            if preferences.isAvailable { sortingSection }
            if let failure = settings.failure ?? preferences.failure {
                Section {
                    Text(verbatim: failure)
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("inboxes-failure")
                }
            }
        }
        .navigationTitle(Text(.ui("Inboxes and tabs")))
        .toolbar { EditButton() }
        .task {
            await settings.refresh()
            await preferences.refresh()
        }
        .refreshable { await settings.refresh() }
        .alert(Text(.ui("New tab")), isPresented: $isNamingTab) {
            TextField(String(localized: .ui("Name")), text: $newTabName)
            Button(String(localized: .ui("Cancel")), role: .cancel) {}
            Button(String(localized: .ui("Add"))) {
                let name = newTabName
                Task { await settings.createTab(named: name) }
            }
        }
    }

    // MARK: Inboxes

    private var inboxSection: some View {
        Section {
            ForEach(settings.inboxes) { inbox in
                NavigationLink {
                    InboxEditorView(sync: sync, inbox: inbox)
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: MailboxSidebarView.title(of: inbox))
                            Text(verbatim: accountNames(inbox.accountIDs.map(\.rawValue)))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(
                            systemName: MailboxSidebarView.symbol(
                                forInboxIcon: inbox.icon, isOther: inbox.isOther))
                    }
                }
                .deleteDisabled(inbox.isOther)
                .accessibilityIdentifier("inbox-\(MailboxSidebarView.title(of: inbox))")
            }
            .onMove { source, destination in
                Task { await settings.moveInboxes(fromOffsets: source, toOffset: destination) }
            }
            .onDelete { offsets in
                let ids = offsets.map { settings.inboxes[$0].id }
                Task { for id in ids { await settings.deleteInbox(id) } }
            }
            NavigationLink {
                InboxEditorView(sync: sync, inbox: nil)
            } label: {
                Label(.ui("New inbox"), systemImage: "plus")
            }
            .accessibilityIdentifier("new-inbox")
        } header: {
            Text(.ui("Inboxes"))
        } footer: {
            Text(
                .ui(
                    "Each inbox shows the mail of the accounts you put in it. Accounts in none of yours are in Other."
                ))
        }
    }

    private func accountNames(_ ids: [String]) -> String {
        let names = ids.map { FilterText.accountName($0, sync.accounts) }
        return names.isEmpty ? String(localized: .ui("No accounts")) : names.joined(separator: ", ")
    }

    // MARK: Tabs

    private var tabSection: some View {
        Section {
            if preferences.isAvailable {
                Toggle(isOn: preferences.binding(\.inboxTabs)) {
                    Text(.ui("Show tabs"))
                }
                .accessibilityIdentifier("show-tabs")
            }
            ForEach(settings.tabs) { tab in
                tabRow(tab)
                    .moveDisabled(tab.builtIn == "primary")
                    .deleteDisabled(tab.builtIn != nil)
            }
            .onMove { source, destination in
                Task { await settings.moveTabs(fromOffsets: source, toOffset: destination) }
            }
            .onDelete { offsets in
                let ids = offsets.map { settings.tabs[$0].id }
                Task { for id in ids { await settings.deleteTab(id) } }
            }
            Button {
                newTabName = ""
                isNamingTab = true
            } label: {
                Label(.ui("New tab"), systemImage: "plus")
            }
            .accessibilityIdentifier("new-tab")
        } header: {
            Text(.ui("Tabs"))
        } footer: {
            Text(
                .ui(
                    "A tab you switch off sends its mail to Primary. Mail is sorted again in the background."
                ))
        }
    }

    @ViewBuilder
    private func tabRow(_ tab: InboxTabInfo) -> some View {
        let name = FilterText.tabName(tab)
        if tab.builtIn != nil {
            Toggle(
                isOn: Binding(
                    get: { tab.isEnabled },
                    set: { on in Task { await settings.setTab(tab.id, enabled: on) } })
            ) {
                Text(verbatim: name)
            }
            .disabled(tab.builtIn == "primary")
            .accessibilityIdentifier("tab-\(tab.id)")
        } else {
            NavigationLink {
                TabNameView(settings: settings, tab: tab)
            } label: {
                Label(name, systemImage: "folder")
            }
            .accessibilityIdentifier("tab-\(name)")
        }
    }

    // MARK: Sorting

    private var sortingSection: some View {
        Section {
            Picker(selection: preferences.binding(\.tabSorting)) {
                ForEach(sortings, id: \.self) { source in
                    Text(sortingName(source)).tag(source)
                }
            } label: {
                Text(.ui("Sorted by"))
            }
            .accessibilityIdentifier("tab-sorting")
            Toggle(isOn: preferences.binding(\.tabSortingOverridesProvider)) {
                Text(.ui("Before your mail provider's own sorting"))
            }
            .accessibilityIdentifier("tab-sorting-overrides")
        } header: {
            Text(.ui("Sorting"))
        } footer: {
            if preferences.capability.tabSortingAssistant == false {
                Text(.ui("The assistant is not available to you, so mail is sorted by rules."))
            }
        }
    }

    /// The server's choices; the assistant only where it may be chosen, or
    /// where it already is.
    private var sortings: [String] {
        let current = preferences.current?.tabSorting
        return preferences.capability.tabSortings.filter {
            $0 != "assistant" || preferences.capability.tabSortingAssistant || $0 == current
        }
    }

    private func sortingName(_ source: String) -> String {
        switch source {
        case "rules": String(localized: .ui("Rules"))
        case "assistant": String(localized: .ui("The assistant"))
        default: source
        }
    }
}

/// Renames one of the user's own tabs.
private struct TabNameView: View {
    let settings: InboxSettings
    let tab: InboxTabInfo

    @State private var name = ""
    @State private var isSaving = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            TextField(String(localized: .ui("Name")), text: $name)
                .accessibilityIdentifier("tab-name")
            if let failure = settings.failure {
                Text(verbatim: failure).foregroundStyle(.red)
            }
        }
        .navigationTitle(Text(.ui("Tab")))
        .onAppear { name = tab.name ?? "" }
        .toolbar {
            Button(String(localized: .ui("Save"))) {
                isSaving = true
                Task {
                    if await settings.renameTab(tab.id, to: name) { dismiss() }
                    isSaving = false
                }
            }
            .disabled(isSaving)
        }
    }
}

/// One inbox: its name, icon and accounts. Other keeps its name and holds the
/// rest, so only its icon is set here.
struct InboxEditorView: View {
    let sync: MailSyncService
    /// Nil: a new inbox.
    let inbox: UnifiedInbox?

    @State private var name = ""
    @State private var icon = "inbox"
    @State private var accountIds: Set<String> = []
    @State private var isSaving = false
    @State private var isLoaded = false
    @Environment(\.dismiss) private var dismiss

    private var settings: InboxSettings { sync.inboxSettings }
    private var isOther: Bool { inbox?.isOther ?? false }

    var body: some View {
        Form {
            if isOther == false {
                Section {
                    TextField(String(localized: .ui("Inbox")), text: $name)
                        .accessibilityIdentifier("inbox-name")
                } header: {
                    Text(.ui("Name"))
                }
            }
            Section {
                Picker(selection: $icon) {
                    ForEach(icons, id: \.self) { name in
                        Label {
                            Text(verbatim: name)
                        } icon: {
                            Image(
                                systemName: MailboxSidebarView.symbol(
                                    forInboxIcon: name, isOther: isOther))
                        }
                        .tag(name)
                    }
                } label: {
                    Label {
                        Text(.ui("Icon"))
                    } icon: {
                        Image(
                            systemName: MailboxSidebarView.symbol(
                                forInboxIcon: icon, isOther: isOther))
                    }
                }
                .pickerStyle(.navigationLink)
            }
            Section {
                ForEach(ownAccounts, id: \.accountKey) { account in
                    let id = account.accountID.rawValue
                    if isOther {
                        if accountIds.contains(id) { Text(verbatim: account.name) }
                    } else {
                        Toggle(
                            isOn: Binding(
                                get: { accountIds.contains(id) },
                                set: { on in
                                    if on { accountIds.insert(id) } else { accountIds.remove(id) }
                                })
                        ) {
                            Text(verbatim: account.name)
                        }
                        .accessibilityIdentifier("inbox-account-\(account.name)")
                    }
                }
            } header: {
                Text(.ui("Accounts"))
            } footer: {
                Text(
                    isOther
                        ? .ui("Other holds the accounts that are in none of your inboxes.")
                        : .ui("An account taken out of its last inbox goes to Other."))
            }
            if let failure = settings.failure {
                Section {
                    Text(verbatim: failure).foregroundStyle(.red)
                        .accessibilityIdentifier("inbox-failure")
                }
            }
            if let inbox, isOther == false {
                Section {
                    Button(String(localized: .ui("Delete inbox")), role: .destructive) {
                        Task { if await settings.deleteInbox(inbox.id) { dismiss() } }
                    }
                }
            }
        }
        .navigationTitle(
            Text(
                inbox.map { MailboxSidebarView.title(of: $0) }
                    ?? String(localized: .ui("New inbox")))
        )
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: load)
        .toolbar {
            Button(String(localized: .ui("Save"))) { save() }
                .disabled(isSaving)
                .accessibilityIdentifier("inbox-save")
        }
    }

    private var ownAccounts: [AccountSnapshot] { sync.accounts.filter(\.isPersonal) }

    /// The server's icons, with the one the inbox has even if it is not
    /// listed.
    private var icons: [String] {
        settings.icons.contains(icon) ? settings.icons : [icon] + settings.icons
    }

    private func load() {
        guard isLoaded == false else { return }
        isLoaded = true
        settings.failure = nil
        name = inbox?.name ?? ""
        icon = inbox?.icon ?? settings.icons.first ?? "inbox"
        accountIds = Set(inbox?.accountIDs.map(\.rawValue) ?? [])
    }

    private func save() {
        isSaving = true
        let ids = ownAccounts.map(\.accountID.rawValue).filter(accountIds.contains)
        Task {
            let saved: Bool
            if let inbox {
                saved = await settings.updateInbox(
                    inbox.id, name: isOther ? nil : name, icon: icon,
                    accountIds: isOther ? nil : ids)
            } else {
                saved = await settings.createInbox(name: name, icon: icon, accountIds: ids)
            }
            isSaving = false
            if saved { dismiss() }
        }
    }
}

#endif

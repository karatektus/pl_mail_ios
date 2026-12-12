#if os(iOS)

public import PLMailCore

import JMAPKit
import SwiftUI

/// Settings → Filters: the person's own, kept on the server (pl_mail#1121),
/// in the order they are tried. The same filters the web lists.
public struct FiltersView: View {
    private let sync: MailSyncService
    private var filters: FilterRules { sync.filters }

    public init(sync: MailSyncService) {
        self.sync = sync
    }

    public var body: some View {
        List {
            if let message = filters.failure {
                Text(verbatim: message).font(.footnote).foregroundStyle(.secondary)
            }

            Section {
                ForEach(filters.rules) { rule in
                    NavigationLink {
                        FilterEditorView(sync: sync, rule: rule)
                    } label: {
                        row(rule)
                    }
                    .accessibilityIdentifier("filter-row:\(rule.name)")
                }
                .onDelete { offsets in
                    let ids = offsets.map { filters.rules[$0].id }
                    Task { for id in ids { await filters.delete(id: id) } }
                }
                .onMove { source, destination in
                    Task { await filters.move(fromOffsets: source, toOffset: destination) }
                }

                NavigationLink {
                    FilterEditorView(sync: sync, rule: nil)
                } label: {
                    Label(.ui("New filter"), systemImage: "plus")
                }
                .accessibilityIdentifier("filter-new")
            } footer: {
                Text(
                    .ui(
                        "New mail is checked against each filter from the top. Drag to change the order."
                    ))
            }
        }
        .overlay {
            if filters.isLoaded && !filters.isAvailable {
                ContentUnavailableView(
                    String(localized: .ui("Filters are not available")),
                    systemImage: "line.3.horizontal.decrease",
                    description: Text(.ui("This server does not offer filters to apps yet.")))
            }
        }
        .navigationTitle(.ui("Filters"))
        .toolbar { EditButton() }
        .task { await filters.refresh() }
        .refreshable { await filters.refresh() }
    }

    private func row(_ rule: MailRule) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: rule.name)
                    .foregroundStyle(rule.isEnabled ? .primary : .secondary)
                Text(verbatim: FilterText.actions(rule.actions, mailboxes: sync.mailboxes))
                    .font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                if rule.isRunning {
                    Label(
                        .ui("Applying to existing mail: \(rule.runProcessed)"),
                        systemImage: "hourglass"
                    )
                    .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if !rule.isEnabled {
                Text(.ui("Off")).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

/// Writing one filter: what it looks for and what it does.
struct FilterEditorView: View {
    let sync: MailSyncService
    let rule: MailRule?

    @Environment(\.dismiss) private var dismiss
    @State private var draft = FilterDraft()
    @State private var isSaving = false
    @State private var isConfirmingDelete = false
    @State private var loaded = false

    private var filters: FilterRules { sync.filters }

    var body: some View {
        Form {
            if let message = filters.failure {
                Text(verbatim: message).font(.footnote).foregroundStyle(.red)
            }

            Section {
                TextField(String(localized: .ui("Name")), text: $draft.name)
                    .accessibilityIdentifier("filter-name")
                Picker(.ui("Runs on"), selection: $draft.accountId) {
                    Text(.ui("Every account")).tag(String?.none)
                    ForEach(accounts, id: \.accountKey) { account in
                        Text(verbatim: account.name).tag(Optional(account.accountID.rawValue))
                    }
                }
            }

            conditionsSection
            actionsSection

            Section {
                Toggle(.ui("On"), isOn: $draft.isEnabled)
                Toggle(.ui("Stop here when it matches"), isOn: $draft.stopProcessing)
            } footer: {
                Text(.ui("Filters further down are not tried for mail this one caught."))
            }

            if let rule {
                Section {
                    Button {
                        Task { await filters.run(id: rule.id) }
                    } label: {
                        Label(.ui("Apply to existing mail"), systemImage: "arrow.clockwise")
                    }
                    .disabled(current?.isRunning ?? false)
                    .accessibilityIdentifier("filter-run")
                    if let current, current.runState != "idle" {
                        Text(FilterText.run(current)).font(.footnote).foregroundStyle(.secondary)
                    }
                    Button(role: .destructive) {
                        isConfirmingDelete = true
                    } label: {
                        Label(.ui("Delete filter"), systemImage: "trash")
                    }
                }
            }
        }
        .navigationTitle(rule == nil ? Text(.ui("New filter")) : Text(verbatim: rule?.name ?? ""))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(.ui("Save")) {
                    Task {
                        isSaving = true
                        if await filters.save(draft, id: rule?.id) { dismiss() }
                        isSaving = false
                    }
                }
                .disabled(!draft.isSavable || isSaving)
                .accessibilityIdentifier("filter-save")
            }
        }
        .confirmationDialog(
            Text(.ui("Delete this filter?")), isPresented: $isConfirmingDelete,
            titleVisibility: .visible
        ) {
            Button(.ui("Delete filter"), role: .destructive) {
                guard let rule else { return }
                Task {
                    await filters.delete(id: rule.id)
                    dismiss()
                }
            }
        } message: {
            Text(.ui("Mail it already acted on stays as it is."))
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            filters.failure = nil
            if let rule { draft = FilterDraft(rule) }
        }
    }

    // MARK: - Conditions

    @ViewBuilder
    private var conditionsSection: some View {
        Section {
            if draft.conditionsAreEditable {
                if draft.conditions.count > 1 {
                    Picker(.ui("Match"), selection: $draft.match) {
                        Text(.ui("All of these")).tag(FilterDraft.Match.all)
                        Text(.ui("Any of these")).tag(FilterDraft.Match.any)
                    }
                }
                ForEach(draft.conditions.indices, id: \.self) { index in
                    conditionRow(index)
                }
                .onDelete { draft.conditions.remove(atOffsets: $0) }
                Button {
                    draft.conditions.append(.init(field: .from))
                } label: {
                    Label(.ui("Add condition"), systemImage: "plus")
                }
                .accessibilityIdentifier("filter-add-condition")
            } else {
                Text(
                    .ui(
                        "These conditions were written on the web and are kept as they are. Change them there."
                    )
                )
                .foregroundStyle(.secondary)
            }
        } header: {
            Text(.ui("When mail"))
        } footer: {
            if draft.conditionsAreEditable && draft.conditions.isEmpty {
                Text(.ui("No conditions: every message."))
            }
        }
    }

    @ViewBuilder
    private func conditionRow(_ index: Int) -> some View {
        let condition = draft.conditions[index]
        Picker(
            .ui("Condition"),
            selection: Binding(
                get: { draft.conditions[index].field },
                set: { draft.conditions[index] = .init(field: $0) })
        ) {
            ForEach(FilterDraft.Field.allCases, id: \.self) { field in
                Text(FilterText.field(field)).tag(field)
            }
        }
        .accessibilityIdentifier("filter-condition-field:\(index)")
        let value = Binding(
            get: { draft.conditions[index].value },
            set: { draft.conditions[index].value = $0 })
        if condition.field.isMailbox {
            Picker(.ui("Label"), selection: value) {
                Text(.ui("Choose")).tag("")
                ForEach(labels, id: \.mailboxID) { label in
                    Text(verbatim: label.name).tag(label.mailboxID.rawValue)
                }
                if !condition.value.isEmpty,
                    !labels.contains(where: { $0.mailboxID.rawValue == condition.value })
                {
                    Text(FilterText.mailboxName(condition.value, sync.mailboxes))
                        .tag(condition.value)
                }
            }
        } else if !condition.field.isFlag {
            TextField(String(localized: FilterText.placeholder(condition.field)), text: value)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("filter-condition-value:\(index)")
        }
    }

    // MARK: - Actions

    private var actionsSection: some View {
        Section {
            ForEach(draft.actions.indices, id: \.self) { index in
                actionRow(index)
            }
            .onDelete { draft.actions.remove(atOffsets: $0) }
            Button {
                draft.actions.append(MailRule.Action(type: "markRead"))
            } label: {
                Label(.ui("Add action"), systemImage: "plus")
            }
        } header: {
            Text(.ui("Then"))
        }
    }

    @ViewBuilder
    private func actionRow(_ index: Int) -> some View {
        let action = draft.actions[index]
        if action.type == "saveToIntegration" {
            // Connections are chosen on the web; kept as they are here.
            Text(FilterText.action(action, mailboxes: sync.mailboxes))
        } else {
            Picker(
                .ui("Action"),
                selection: Binding(
                    get: { draft.actions[index].type },
                    set: { draft.actions[index] = MailRule.Action(type: $0) })
            ) {
                ForEach(FilterText.offeredActions, id: \.self) { type in
                    Text(FilterText.actionName(type)).tag(type)
                }
            }
            .accessibilityIdentifier("filter-action-type:\(index)")
            switch action.type {
            case "applyLabel", "removeLabel", "moveToFolder":
                Picker(
                    .ui("Label"),
                    selection: Binding(
                        get: { draft.actions[index].mailboxId ?? "" },
                        set: { draft.actions[index].mailboxId = $0.isEmpty ? nil : $0 })
                ) {
                    Text(.ui("Choose")).tag("")
                    ForEach(labels, id: \.mailboxID) { label in
                        Text(verbatim: label.name).tag(label.mailboxID.rawValue)
                    }
                    if let id = action.mailboxId,
                        !labels.contains(where: { $0.mailboxID.rawValue == id })
                    {
                        Text(FilterText.mailboxName(id, sync.mailboxes)).tag(id)
                    }
                }
                .accessibilityIdentifier("filter-action-label:\(index)")
            case "fileInCategory":
                Picker(
                    .ui("Tab"),
                    selection: Binding(
                        get: { draft.actions[index].inboxTabId ?? "" },
                        set: { draft.actions[index].inboxTabId = $0.isEmpty ? nil : $0 })
                ) {
                    Text(.ui("Choose")).tag("")
                    ForEach(FilterText.builtInTabs, id: \.self) { tab in
                        Text(FilterText.tabName(tab)).tag(tab)
                    }
                    if let tab = action.inboxTabId, !FilterText.builtInTabs.contains(tab) {
                        Text(.ui("A tab of your own")).tag(tab)
                    }
                }
            default:
                EmptyView()
            }
        }
    }

    // MARK: - Data

    private var current: MailRule? {
        filters.rules.first { $0.id == rule?.id }
    }

    private var accounts: [AccountSnapshot] {
        sync.accounts.filter(\.isPersonal)
    }

    /// The person's own labels, once each: in the filter's account when it
    /// has one, else the first account that has the label.
    private var labels: [MailboxSnapshot] {
        let personal = Set(accounts.map(\.accountKey))
        let account = accounts.first { $0.accountID.rawValue == draft.accountId }?.accountKey
        var seen = Set<String>()
        return sync.mailboxes
            .filter { $0.role == nil && personal.contains($0.accountKey) }
            .filter { account == nil || $0.accountKey == account }
            .filter { seen.insert($0.labelID?.rawValue ?? $0.mailboxID.rawValue).inserted }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// The words for filters, in one place.
enum FilterText {
    static let offeredActions = [
        "applyLabel", "removeLabel", "moveToFolder", "fileInCategory", "markRead", "star",
        "archive", "trash", "markSpam",
    ]

    static let builtInTabs = ["primary", "social", "promotions", "updates", "forums"]

    static func field(_ field: FilterDraft.Field) -> LocalizedStringResource {
        switch field {
        case .from: .ui("From contains")
        case .fromAddress: .ui("From address is")
        case .fromDomain: .ui("From domain is")
        case .to: .ui("To contains")
        case .cc: .ui("Cc contains")
        case .subject: .ui("Subject contains")
        case .body: .ui("Body contains")
        case .text: .ui("Anywhere contains")
        case .listId: .ui("Mailing list is")
        case .filename: .ui("Attachment name contains")
        case .hasAttachment: .ui("Has an attachment")
        case .hasLabel: .ui("Has label")
        case .notLabel: .ui("Does not have label")
        }
    }

    static func placeholder(_ field: FilterDraft.Field) -> LocalizedStringResource {
        switch field {
        case .fromAddress: .ui("name@example.com")
        case .fromDomain: .ui("example.com")
        case .listId: .ui("list.example.com")
        default: .ui("Text")
        }
    }

    static func actionName(_ type: String) -> LocalizedStringResource {
        switch type {
        case "applyLabel": .ui("Apply label")
        case "removeLabel": .ui("Remove label")
        case "moveToFolder": .ui("Move to")
        case "fileInCategory": .ui("Show in tab")
        case "markRead": .ui("Mark as read")
        case "star": .ui("Star")
        case "archive": .ui("Archive")
        case "trash": .ui("Move to Trash")
        case "markSpam": .ui("Mark as spam")
        case "saveToIntegration": .ui("Save attachments to a connection")
        default: .ui("Unknown action")
        }
    }

    static func tabName(_ tab: String) -> LocalizedStringResource {
        switch tab {
        case "primary": .ui("Primary")
        case "social": .ui("Social")
        case "promotions": .ui("Promotions")
        case "updates": .ui("Updates")
        case "forums": .ui("Forums")
        default: .ui("A tab of your own")
        }
    }

    static func mailboxName(_ id: String, _ mailboxes: [MailboxSnapshot]) -> String {
        mailboxes.first { $0.mailboxID.rawValue == id }?.name ?? String(localized: .ui("A label"))
    }

    static func action(_ action: MailRule.Action, mailboxes: [MailboxSnapshot]) -> String {
        let name = String(localized: actionName(action.type))
        if let id = action.mailboxId { return "\(name): \(mailboxName(id, mailboxes))" }
        if let tab = action.inboxTabId { return "\(name): \(String(localized: tabName(tab)))" }
        if let folder = action.folder { return "\(name): \(folder)" }
        return name
    }

    static func actions(_ actions: [MailRule.Action], mailboxes: [MailboxSnapshot]) -> String {
        actions.map { action($0, mailboxes: mailboxes) }.formatted(.list(type: .and))
    }

    static func run(_ rule: MailRule) -> LocalizedStringResource {
        switch rule.runState {
        case "queued": .ui("Waiting to apply to existing mail.")
        case "running": .ui("Applying to existing mail: \(rule.runProcessed)")
        case "completed": .ui("Applied to existing mail: \(rule.runProcessed) messages.")
        case "failed": .ui("Applying to existing mail stopped with an error.")
        default: .ui("Not applied to existing mail yet.")
        }
    }
}

#endif

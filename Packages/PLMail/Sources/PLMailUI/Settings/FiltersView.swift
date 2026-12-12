#if os(iOS)

public import PLMailCore

import JMAPKit
import SwiftUI

/// Settings → Filters: the person's own, and each shared mailbox's they
/// manage, kept on the server (pl_mail#1121) in the order they are tried.
/// The same filters the web lists; what a filter may say is the server's to
/// decide, and the editor shows its answer.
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

            section(mailbox: nil)
            ForEach(filters.mailboxes, id: \.self) { mailbox in
                section(mailbox: mailbox)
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

    private func section(mailbox: String?) -> some View {
        let rules = filters.list(mailbox: mailbox)
        return Section {
            ForEach(rules) { rule in
                NavigationLink {
                    FilterEditorView(sync: sync, rule: rule, draft: FilterDraft(rule))
                } label: {
                    row(rule)
                }
                .accessibilityIdentifier("filter-row:\(rule.name)")
            }
            .onDelete { offsets in
                let ids = offsets.map { rules[$0].id }
                Task { for id in ids { await filters.delete(id: id) } }
            }
            .onMove { source, destination in
                Task {
                    await filters.move(mailbox: mailbox, fromOffsets: source, toOffset: destination)
                }
            }

            NavigationLink {
                FilterEditorView(
                    sync: sync, rule: nil,
                    draft: mailbox.map(FilterDraft.init(mailbox:)) ?? FilterDraft())
            } label: {
                Label(.ui("New filter"), systemImage: "plus")
            }
            .accessibilityIdentifier(mailbox.map { "filter-new:\($0)" } ?? "filter-new")
        } header: {
            if let mailbox {
                Text(verbatim: FilterText.accountName(mailbox, sync.accounts))
            } else if !filters.mailboxes.isEmpty {
                Text(.ui("Yours"))
            }
        } footer: {
            if mailbox == nil {
                Text(
                    .ui(
                        "New mail is checked against each filter from the top. Drag to change the order."
                    ))
            } else {
                Text(.ui("Run on this mailbox's mail, for everyone who reads it."))
            }
        }
    }

    private func row(_ rule: MailRule) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: rule.name)
                    .foregroundStyle(rule.isEnabled ? .primary : .secondary)
                Text(verbatim: FilterText.actions(rule.actions, sync: sync))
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
    @State private var draft: FilterDraft
    @State private var isSaving = false
    @State private var isConfirmingDelete = false
    @State private var preview: MailRulePreview.Result?

    private var filters: FilterRules { sync.filters }

    init(sync: MailSyncService, rule: MailRule?, draft: FilterDraft) {
        self.sync = sync
        self.rule = rule
        _draft = State(wrappedValue: draft)
    }

    var body: some View {
        Form {
            if let message = filters.failure {
                Text(verbatim: message).font(.footnote).foregroundStyle(.red)
                    .accessibilityIdentifier("filter-failure")
            }

            Section {
                TextField(String(localized: .ui("Name")), text: $draft.name)
                    .accessibilityIdentifier("filter-name")
                if draft.ofMailbox, let mailbox = draft.accountId {
                    LabeledContent(.ui("Runs on")) {
                        Text(verbatim: FilterText.accountName(mailbox, sync.accounts))
                    }
                } else {
                    Picker(.ui("Runs on"), selection: $draft.accountId) {
                        Text(.ui("Every account")).tag(String?.none)
                        ForEach(personalAccounts, id: \.accountKey) { account in
                            Text(verbatim: account.name).tag(Optional(account.accountID.rawValue))
                        }
                    }
                }
            }

            FilterGroupSections(
                group: $draft.root, sync: sync, labels: labels, depth: 0, preview: preview)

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
                .disabled(isSaving)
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
        .onAppear { filters.failure = nil }
        .task(id: draft.accountId) { await filters.loadChoices(accountId: draft.accountId) }
        // The server's answer as the conditions change, a moment after the
        // last change: valid or not, and how much mail it catches.
        .task(id: PreviewKey(conditions: draft.conditionsJSON, accountId: draft.accountId)) {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            preview = await filters.preview(draft)
        }
    }

    private struct PreviewKey: Hashable {
        var conditions: JSONValue
        var accountId: String?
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
        Picker(
            .ui("Action"),
            selection: Binding(
                get: { draft.actions[index].type },
                set: { draft.actions[index] = MailRule.Action(type: $0) })
        ) {
            ForEach(actionTypes, id: \.self) { type in
                Text(FilterText.actionName(type)).tag(type)
            }
        }
        .accessibilityIdentifier("filter-action-type:\(index)")
        switch action.type {
        case "applyLabel", "removeLabel", "moveToFolder":
            LabelChoice(
                selection: Binding(
                    get: { draft.actions[index].labelId ?? "" },
                    set: { draft.actions[index].labelId = $0.isEmpty ? nil : $0 }),
                labels: labels, sync: sync
            )
            .accessibilityIdentifier("filter-action-label:\(index)")
        case "fileInCategory":
            Picker(
                .ui("Tab"),
                selection: Binding(
                    get: { draft.actions[index].inboxTabId ?? "" },
                    set: { draft.actions[index].inboxTabId = $0.isEmpty ? nil : $0 })
            ) {
                Text(.ui("Choose")).tag("")
                ForEach(tabs) { tab in
                    Text(verbatim: FilterText.tabName(tab)).tag(tab.id)
                }
                if let id = action.inboxTabId, !tabs.contains(where: { $0.id == id }) {
                    Text(.ui("A tab that no longer exists")).tag(id)
                }
            }
        case "saveToIntegration":
            Picker(
                .ui("Connection"),
                selection: Binding(
                    get: { draft.actions[index].integrationId ?? "" },
                    set: { draft.actions[index].integrationId = $0.isEmpty ? nil : $0 })
            ) {
                Text(.ui("Choose")).tag("")
                ForEach(filters.integrations) { integration in
                    Text(verbatim: integration.name).tag(integration.id)
                }
                if let id = action.integrationId,
                    !filters.integrations.contains(where: { $0.id == id })
                {
                    Text(.ui("A connection you cannot use here")).tag(id)
                }
            }
            TextField(
                String(localized: .ui("Folder (optional)")),
                text: Binding(
                    get: { draft.actions[index].folder ?? "" },
                    set: { draft.actions[index].folder = $0.isEmpty ? nil : $0 })
            )
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        default:
            EmptyView()
        }
    }

    // MARK: - Data

    private var current: MailRule? {
        filters.rules.first { $0.id == rule?.id }
    }

    private var actionTypes: [String] {
        let offered =
            filters.vocabulary.actions.isEmpty
            ? FilterText.actionOrder : filters.vocabulary.actions
        return FilterText.actionOrder.filter(offered.contains)
            + offered.filter { !FilterText.actionOrder.contains($0) }
    }

    /// The built-ins that are on, the person's own, and whatever this filter
    /// already files into.
    private var tabs: [InboxTabInfo] {
        filters.tabs.filter { tab in
            tab.isEnabled || draft.actions.contains { $0.inboxTabId == tab.id }
        }
    }

    private var personalAccounts: [AccountSnapshot] {
        sync.accounts.filter(\.isPersonal)
    }

    /// What this filter's labels may be: the person's own, or the mailbox's.
    /// Once each, by label id.
    private var labels: [MailboxSnapshot] {
        let keys: Set<String> =
            draft.ofMailbox
            ? Set(
                sync.accounts.filter { $0.accountID.rawValue == draft.accountId }.map(\.accountKey))
            : Set(personalAccounts.map(\.accountKey))
        var seen = Set<String>()
        return sync.mailboxes
            .filter { keys.contains($0.accountKey) && $0.labelID != nil }
            .filter { seen.insert($0.labelID?.rawValue ?? "").inserted }
            .sorted { ($0.role == nil ? 1 : 0, $0.name) < ($1.role == nil ? 1 : 0, $1.name) }
    }
}

/// A group of conditions, as sections of the editor's form: what it needs
/// (all, any or none), its conditions, and groups inside it one level down.
struct FilterGroupSections: View {
    @Binding var group: FilterNode
    let sync: MailSyncService
    let labels: [MailboxSnapshot]
    let depth: Int
    var preview: MailRulePreview.Result?

    private var vocabulary: RulesCapability { sync.filters.vocabulary }

    var body: some View {
        Section {
            Picker(.ui("Mail matches"), selection: opBinding) {
                Text(.ui("All of these")).tag(FilterNode.Operator.all)
                Text(.ui("Any of these")).tag(FilterNode.Operator.any)
                Text(.ui("None of these")).tag(FilterNode.Operator.none)
            }
            .accessibilityIdentifier("filter-group-op:\(depth)")
            ForEach(group.children.indices, id: \.self) { index in
                if group.children[index].isGroup {
                    NavigationLink {
                        FilterGroupPage(
                            group: $group.children[index], sync: sync, labels: labels,
                            depth: depth + 1)
                    } label: {
                        Text(FilterText.groupSummary(group.children[index]))
                    }
                } else {
                    FilterConditionRow(
                        node: $group.children[index], sync: sync, labels: labels,
                        identifier: "\(depth).\(index)")
                }
            }
            .onDelete { group.children.remove(atOffsets: $0) }
            Button {
                group.children.append(FilterText.newCondition(vocabulary))
            } label: {
                Label(.ui("Add condition"), systemImage: "plus")
            }
            .accessibilityIdentifier("filter-add-condition:\(depth)")
            if depth + 1 < vocabulary.maxDepth {
                Button {
                    group.children.append(
                        .group(.any, [FilterText.newCondition(vocabulary)]))
                } label: {
                    Label(.ui("Add group"), systemImage: "plus.square.on.square")
                }
                .accessibilityIdentifier("filter-add-group:\(depth)")
            }
        } header: {
            Text(depth == 0 ? .ui("When mail") : .ui("Group"))
        } footer: {
            if depth == 0 {
                VStack(alignment: .leading, spacing: 4) {
                    if group.children.isEmpty {
                        Text(.ui("No conditions: every message."))
                    }
                    if let preview {
                        if preview.valid {
                            let count = preview.count ?? 0
                            Text(
                                preview.capped == true
                                    ? .ui("Would catch more than \(count) messages.")
                                    : .ui("Would catch \(count) messages.")
                            )
                            .accessibilityIdentifier("filter-preview")
                        } else {
                            Text(verbatim: preview.error ?? "")
                                .foregroundStyle(.red)
                                .accessibilityIdentifier("filter-preview-error")
                        }
                    }
                }
            }
        }
    }

    private var opBinding: Binding<FilterNode.Operator> {
        Binding(get: { group.op ?? .all }, set: { group.op = $0 })
    }
}

/// A group one level down, on a page of its own.
struct FilterGroupPage: View {
    @Binding var group: FilterNode
    let sync: MailSyncService
    let labels: [MailboxSnapshot]
    let depth: Int

    var body: some View {
        Form {
            FilterGroupSections(group: $group, sync: sync, labels: labels, depth: depth)
        }
        .navigationTitle(.ui("Group"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// One condition: which one, and its value, in the input its kind takes.
struct FilterConditionRow: View {
    @Binding var node: FilterNode
    let sync: MailSyncService
    let labels: [MailboxSnapshot]
    let identifier: String

    private var vocabulary: RulesCapability { sync.filters.vocabulary }
    private var kind: String? { vocabulary.kind(of: node.key) }

    var body: some View {
        Picker(
            .ui("Condition"),
            selection: Binding(
                get: { node.key },
                set: { key in
                    node.key = key
                    node.value = FilterText.defaultValue(
                        for: key, kind: vocabulary.kind(of: key), vocabulary: vocabulary)
                })
        ) {
            ForEach(FilterText.kindOrder, id: \.self) { kind in
                Section {
                    ForEach(vocabulary.conditions[kind] ?? [], id: \.self) { key in
                        Text(FilterText.conditionName(key)).tag(key)
                    }
                }
            }
            if kind == nil {
                Text(verbatim: node.key).tag(node.key)
            }
        }
        .accessibilityIdentifier("filter-condition-field:\(identifier)")
        valueEditor
    }

    @ViewBuilder
    private var valueEditor: some View {
        switch kind {
        case "text", "sender", "pattern":
            TextField(String(localized: FilterText.placeholder(node.key)), text: stringValue)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("filter-condition-value:\(identifier)")
        case "header":
            TextField(String(localized: .ui("Header name, e.g. X-Priority")), text: headerPart(0))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            TextField(
                node.key == "headerPattern"
                    ? String(localized: .ui("Value, * for any text"))
                    : String(localized: .ui("Contains (optional)")),
                text: headerPart(1)
            )
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        case "integer":
            LabeledContent(.ui("Kilobytes")) {
                TextField("0", value: kilobytes, format: .number)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
            }
        case "date":
            DatePicker(.ui("Date"), selection: dateValue, displayedComponents: .date)
        case "boolean":
            Toggle(.ui("Yes"), isOn: boolValue)
        case "keyword":
            Picker(.ui("Flag"), selection: stringValue) {
                ForEach(vocabulary.keywords, id: \.self) { keyword in
                    Text(FilterText.keywordName(keyword)).tag(keyword)
                }
            }
        case "label":
            LabelChoice(selection: stringValue, labels: labels, sync: sync)
        default:
            Text(verbatim: FilterText.raw(node.value)).foregroundStyle(.secondary)
        }
    }

    private var stringValue: Binding<String> {
        Binding(get: { node.value.stringValue ?? "" }, set: { node.value = .string($0) })
    }

    private var boolValue: Binding<Bool> {
        Binding(get: { node.value == .bool(true) }, set: { node.value = .bool($0) })
    }

    /// Sizes are bytes on the wire and kilobytes here.
    private var kilobytes: Binding<Int> {
        Binding(
            get: { (node.value.intValue ?? 0) / 1024 },
            set: { node.value = .int(max(0, $0) * 1024) })
    }

    private var dateValue: Binding<Date> {
        Binding(
            get: { node.value.stringValue.flatMap(FilterText.utcDate) ?? .now },
            set: { node.value = .string(FilterText.utcString($0)) })
    }

    /// [name] or [name, value]: an empty value is left out, which `header`
    /// reads as "has this header".
    private func headerPart(_ index: Int) -> Binding<String> {
        Binding(
            get: {
                let parts = node.value.arrayValue ?? []
                return index < parts.count ? parts[index].stringValue ?? "" : ""
            },
            set: { text in
                var parts = (node.value.arrayValue ?? []).map { $0.stringValue ?? "" }
                while parts.count < 2 { parts.append("") }
                parts[index] = text
                if parts[1].isEmpty, node.key == "header" { parts.removeLast() }
                node.value = .array(parts.map(JSONValue.string))
            })
    }
}

/// Picking one label by its id.
struct LabelChoice: View {
    @Binding var selection: String
    let labels: [MailboxSnapshot]
    let sync: MailSyncService

    var body: some View {
        Picker(.ui("Label"), selection: $selection) {
            Text(.ui("Choose")).tag("")
            ForEach(labels, id: \.mailboxID) { label in
                Text(verbatim: label.name).tag(label.labelID?.rawValue ?? "")
            }
            if !selection.isEmpty, !labels.contains(where: { $0.labelID?.rawValue == selection }) {
                Text(verbatim: FilterText.labelName(selection, sync.mailboxes)).tag(selection)
            }
        }
    }
}

/// The words for filters, in one place.
enum FilterText {
    static let actionOrder = [
        "applyLabel", "removeLabel", "moveToFolder", "fileInCategory", "markRead", "star",
        "archive", "trash", "markSpam", "saveToIntegration",
    ]

    static let kindOrder = [
        "sender", "text", "pattern", "label", "boolean", "keyword", "integer", "date", "header",
    ]

    static func newCondition(_ vocabulary: RulesCapability) -> FilterNode {
        let key = vocabulary.conditions["text"]?.first ?? "from"
        return .condition(
            key, defaultValue(for: key, kind: vocabulary.kind(of: key), vocabulary: vocabulary))
    }

    static func defaultValue(
        for key: String, kind: String?, vocabulary: RulesCapability
    )
        -> JSONValue
    {
        switch kind {
        case "header":
            key == "headerPattern" ? .array([.string(""), .string("")]) : .array([.string("")])
        case "integer": .int(1024 * 1024)
        case "date": .string(utcString(Calendar.current.startOfDay(for: .now)))
        case "boolean": .bool(true)
        case "keyword": .string(vocabulary.keywords.first ?? "$seen")
        default: .string("")
        }
    }

    static func conditionName(_ key: String) -> LocalizedStringResource {
        switch key {
        case "from": .ui("From contains")
        case "to": .ui("To contains")
        case "cc": .ui("Cc contains")
        case "bcc": .ui("Bcc contains")
        case "subject": .ui("Subject contains")
        case "body": .ui("Body contains")
        case "filename": .ui("Attachment name contains")
        case "text": .ui("Anywhere contains")
        case "listId": .ui("Mailing list is")
        case "fromAddress": .ui("From address is")
        case "fromDomain": .ui("From domain is")
        case "fromAddressPattern": .ui("From address matches")
        case "fromDomainPattern": .ui("From domain matches")
        case "subjectPattern": .ui("Subject matches")
        case "header": .ui("Has header")
        case "headerPattern": .ui("Header matches")
        case "minSize": .ui("Larger than")
        case "maxSize": .ui("Smaller than")
        case "hasLabel": .ui("Has label")
        case "notLabel": .ui("Does not have label")
        case "before": .ui("Received before")
        case "after": .ui("Received after")
        case "hasAttachment": .ui("Has an attachment")
        case "hasKeyword": .ui("Is")
        case "notKeyword": .ui("Is not")
        default: .ui("Condition \(key)")
        }
    }

    static func placeholder(_ key: String) -> LocalizedStringResource {
        switch key {
        case "fromAddress": .ui("name@example.com")
        case "fromDomain": .ui("example.com")
        case "listId": .ui("list.example.com")
        case "fromAddressPattern": .ui("invoice-*@example.com")
        case "fromDomainPattern": .ui("*.example.com")
        case "subjectPattern": .ui("Order * shipped")
        default: .ui("Text")
        }
    }

    static func keywordName(_ keyword: String) -> LocalizedStringResource {
        switch keyword {
        case "$seen": .ui("Read")
        case "$flagged": .ui("Starred")
        case "$draft": .ui("Draft")
        case "$answered": .ui("Answered")
        default: .ui("Flag \(keyword)")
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

    /// What a group says, by its conditions: "Any of: From contains shop,
    /// Subject contains Order". Named rather than counted, so the row says
    /// something and no plural is needed.
    static func groupSummary(_ node: FilterNode) -> LocalizedStringResource {
        let parts = node.children.map { child -> String in
            if child.isGroup { return String(localized: groupSummary(child)) }
            let value = child.value.stringValue ?? child.value.intValue.map(String.init) ?? ""
            let name = String(localized: conditionName(child.key))
            return value.isEmpty ? name : "\(name) \(value)"
        }
        let list = parts.joined(separator: ", ")
        switch node.op ?? .all {
        case .all: return .ui("All of: \(list)")
        case .any: return .ui("Any of: \(list)")
        case .none: return .ui("None of: \(list)")
        }
    }

    static func tabName(_ tab: InboxTabInfo) -> String {
        if let name = tab.name { return name }
        switch tab.builtIn ?? tab.id {
        case "primary": return String(localized: .ui("Primary"))
        case "social": return String(localized: .ui("Social"))
        case "promotions": return String(localized: .ui("Promotions"))
        case "updates": return String(localized: .ui("Updates"))
        case "forums": return String(localized: .ui("Forums"))
        default: return tab.id
        }
    }

    static func labelName(_ id: String, _ mailboxes: [MailboxSnapshot]) -> String {
        mailboxes.first { $0.labelID?.rawValue == id }?.name ?? String(localized: .ui("A label"))
    }

    static func accountName(_ id: String, _ accounts: [AccountSnapshot]) -> String {
        accounts.first { $0.accountID.rawValue == id }?.name ?? id
    }

    @MainActor
    static func action(_ action: MailRule.Action, sync: MailSyncService) -> String {
        let name = String(localized: actionName(action.type))
        if let id = action.labelId { return "\(name): \(labelName(id, sync.mailboxes))" }
        if let id = action.inboxTabId {
            let tab = sync.filters.tabs.first { $0.id == id }
            return "\(name): \(tab.map(tabName) ?? id)"
        }
        if let folder = action.folder { return "\(name): \(folder)" }
        return name
    }

    @MainActor
    static func actions(_ actions: [MailRule.Action], sync: MailSyncService) -> String {
        actions.map { action($0, sync: sync) }.formatted(.list(type: .and))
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

    static func raw(_ value: JSONValue) -> String {
        (try? String(decoding: JSONEncoder().encode(value), as: UTF8.self)) ?? ""
    }

    nonisolated(unsafe) private static let utc: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    static func utcDate(_ string: String) -> Date? { utc.date(from: string) }
    static func utcString(_ date: Date) -> String { utc.string(from: date) }
}

#endif

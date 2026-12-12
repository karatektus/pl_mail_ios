#if os(iOS)

public import PLMailCore

import JMAPKit
import SwiftUI

/// The editor this app has for a link of the catalogue (`screen`), or nil to
/// open the card on the web.
typealias NativeSettingsScreen = @MainActor (String) -> AnyView?

/// Settings as the web has them, built from the server's catalogue
/// (pl_mail#1030): one row per area here, its pages and cards one level down.
/// Nothing on these screens is a copy of a web card — labels, choices, limits
/// and refusals all come from the server, in the person's language.
struct CatalogueAreasSection: View {
    let catalogue: SettingsCatalogue
    let nativeScreen: NativeSettingsScreen

    var body: some View {
        Section {
            ForEach(catalogue.tree) { area in
                let pages = area.pages.filter(\.visible)
                if pages.isEmpty == false {
                    NavigationLink {
                        if pages.count == 1, let page = pages.first {
                            CataloguePageView(
                                catalogue: catalogue, page: page, nativeScreen: nativeScreen)
                        } else {
                            CatalogueAreaView(
                                catalogue: catalogue, area: area, nativeScreen: nativeScreen)
                        }
                    } label: {
                        Label(area.label, systemImage: Self.symbol(for: area.id))
                    }
                    .accessibilityIdentifier("catalogue-area-\(area.id)")
                }
            }
        } header: {
            Text(.ui("Settings"))
        } footer: {
            if let version = catalogue.serverVersion {
                Text(.ui("Server \(version)"))
            }
        }
    }

    static func symbol(for area: String) -> String {
        switch area {
        case "account": "person.crop.circle"
        case "general": "slider.horizontal.3"
        case "mail_accounts": "at"
        case "inbox": "tray"
        case "search": "magnifyingglass"
        case "reading_writing": "pencil"
        case "calendar_contacts": "calendar"
        case "assistant": "wand.and.sparkles"
        case "integrations": "puzzlepiece.extension"
        default: "gearshape"
        }
    }
}

/// An area's pages.
struct CatalogueAreaView: View {
    let catalogue: SettingsCatalogue
    let area: CatalogueArea
    let nativeScreen: NativeSettingsScreen

    var body: some View {
        List {
            ForEach(area.pages.filter(\.visible)) { page in
                NavigationLink(page.label) {
                    // A page that is nothing but one of this app's editors
                    // opens it, rather than a page with one row to tap.
                    if let editor = catalogue.soleScreen(of: page).flatMap(nativeScreen) {
                        editor
                    } else {
                        CataloguePageView(
                            catalogue: catalogue, page: page, nativeScreen: nativeScreen)
                    }
                }
                .accessibilityIdentifier("catalogue-page-\(page.id)")
            }
        }
        .navigationTitle(Text(verbatim: area.label))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A page: its cards as sections, each setting drawn by its type.
struct CataloguePageView: View {
    let catalogue: SettingsCatalogue
    let page: CatalogueArea.Page
    let nativeScreen: NativeSettingsScreen

    var body: some View {
        Form {
            ForEach(page.cards) { card in
                let settings = catalogue.settings(inCard: card.id)
                if settings.isEmpty == false {
                    Section {
                        ForEach(settings) { setting in
                            CatalogueRow(
                                catalogue: catalogue, setting: setting, nativeScreen: nativeScreen)
                        }
                    } header: {
                        // A card that is one row of its own name: the row says it.
                        if settings.count > 1 || settings.first?.label != card.label {
                            Text(verbatim: card.label)
                        }
                    }
                }
            }
        }
        .navigationTitle(Text(verbatim: page.label))
        .navigationBarTitleDisplayMode(.inline)
        .task { await catalogue.refresh() }
    }
}

/// Every setting whose text matches, drawn in place with where it lives.
struct CatalogueSearchResults: View {
    let catalogue: SettingsCatalogue
    let query: String
    let nativeScreen: NativeSettingsScreen

    var body: some View {
        let found = catalogue.search(query).filter(\.visible)
        if found.isEmpty {
            ContentUnavailableView.search(text: query)
        } else {
            ForEach(found) { setting in
                Section {
                    CatalogueRow(catalogue: catalogue, setting: setting, nativeScreen: nativeScreen)
                } header: {
                    Text(verbatim: crumb(for: setting))
                }
            }
        }
    }

    private func crumb(for setting: CatalogueSetting) -> String {
        guard let area = catalogue.tree.first(where: { $0.id == setting.area }),
            let page = area.pages.first(where: { $0.id == setting.page })
        else { return "" }
        let card = page.cards.first { $0.id == setting.card }?.label
        // A page with one card often shares its name: said once.
        var parts = [area.label, page.label]
        if let card, card != page.label { parts.append(card) }
        return parts.joined(separator: " › ")
    }
}

/// One setting, drawn by its type, with its hint, why it cannot be changed,
/// and the server's refusal of the last value under it.
struct CatalogueRow: View {
    let catalogue: SettingsCatalogue
    let setting: CatalogueSetting
    let nativeScreen: NativeSettingsScreen

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            control
                .disabled(setting.enabled == false)
            if let hint = setting.hint, setting.type != "link" {
                Text(verbatim: hint).font(.caption).foregroundStyle(.secondary)
            }
            if let reason = setting.disabledReason {
                Text(verbatim: reason).font(.caption).foregroundStyle(.secondary)
            }
            if let refusal = catalogue.refusals[setting.id] {
                Text(verbatim: refusal).font(.caption).foregroundStyle(.red)
                    .accessibilityIdentifier("catalogue-refusal-\(setting.id)")
            }
        }
    }

    @ViewBuilder
    private var control: some View {
        switch setting.type {
        case "boolean":
            Toggle(isOn: boolBinding) { Text(verbatim: setting.label) }
                .accessibilityIdentifier("catalogue-\(setting.id)")
        case "choice":
            CatalogueChoice(catalogue: catalogue, setting: setting)
        case "number":
            CatalogueNumber(catalogue: catalogue, setting: setting)
        case "text":
            CatalogueText(catalogue: catalogue, setting: setting)
        default:
            link
        }
    }

    /// A screen of its own: this app's editor where it has one, the web
    /// otherwise — and for a kind of control this build does not know.
    @ViewBuilder
    private var link: some View {
        if let screen = setting.screen, let destination = nativeScreen(screen) {
            NavigationLink {
                destination
            } label: {
                Text(verbatim: setting.label)
            }
            .accessibilityIdentifier("catalogue-\(setting.id)")
        } else if let url = setting.url {
            Link(destination: url) {
                HStack {
                    Text(verbatim: setting.label).foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: "arrow.up.right.square").foregroundStyle(.secondary)
                }
            }
            .accessibilityIdentifier("catalogue-\(setting.id)")
        }
    }

    private var boolBinding: Binding<Bool> {
        Binding(
            get: { if case .bool(let on) = setting.value { on } else { false } },
            set: { on in Task { await catalogue.set(setting.id, to: .bool(on)) } })
    }
}

/// A choice: a menu for a few options, a searchable list for many (time zones).
private struct CatalogueChoice: View {
    let catalogue: SettingsCatalogue
    let setting: CatalogueSetting

    /// The options with `null` first where it is a value of its own.
    private var options: [(value: JSONValue, label: String)] {
        var all = setting.options.map { (value: $0.value, label: $0.label) }
        if setting.nullable {
            all.insert((value: .null, label: setting.nullLabel ?? ""), at: 0)
        }
        return all
    }

    private var current: JSONValue { setting.value ?? .null }

    var body: some View {
        if options.count <= 8 {
            Picker(
                selection: Binding(
                    get: { current },
                    set: { value in Task { await catalogue.set(setting.id, to: value) } })
            ) {
                ForEach(options, id: \.value) { option in
                    Text(verbatim: option.label).tag(option.value)
                }
            } label: {
                Text(verbatim: setting.label)
            }
            .accessibilityIdentifier("catalogue-\(setting.id)")
        } else {
            NavigationLink {
                CatalogueLongChoice(catalogue: catalogue, setting: setting, options: options)
            } label: {
                LabeledContent {
                    Text(verbatim: options.first { $0.value == current }?.label ?? "")
                } label: {
                    Text(verbatim: setting.label)
                }
            }
            .accessibilityIdentifier("catalogue-\(setting.id)")
        }
    }
}

private struct CatalogueLongChoice: View {
    let catalogue: SettingsCatalogue
    let setting: CatalogueSetting
    let options: [(value: JSONValue, label: String)]
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let shown =
            query.isEmpty
            ? options
            : options.filter {
                $0.label.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
        List(shown, id: \.value) { option in
            Button {
                Task { await catalogue.set(setting.id, to: option.value) }
                dismiss()
            } label: {
                HStack {
                    Text(verbatim: option.label).foregroundStyle(.primary)
                    Spacer()
                    if option.value == (setting.value ?? .null) {
                        Image(systemName: "checkmark").foregroundStyle(.tint)
                    }
                }
            }
        }
        .searchable(text: $query)
        .navigationTitle(Text(verbatim: setting.label))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A number: a field and a stepper, and a switch for `null` where that is a
/// value of its own ("Never", "Forever"). No range is enforced here: the
/// server refuses what it will not take, and says so under the row.
private struct CatalogueNumber: View {
    let catalogue: SettingsCatalogue
    let setting: CatalogueSetting
    @State private var draft: Int?

    private var number: Int? { setting.value?.intValue }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if setting.nullable {
                Toggle(
                    isOn: Binding(
                        get: { number == nil },
                        set: { isNull in
                            let fallback = setting.default?.intValue ?? Int(setting.min ?? 0)
                            Task {
                                await catalogue.set(setting.id, to: isNull ? .null : .int(fallback))
                            }
                        })
                ) {
                    Text(verbatim: setting.label)
                    Text(verbatim: setting.nullLabel ?? "")
                }
                .accessibilityIdentifier("catalogue-\(setting.id)-null")
            }
            if let number {
                HStack {
                    Text(verbatim: setting.nullable ? "" : setting.label)
                    Spacer()
                    TextField(value: $draft, format: .number) {
                        Text(verbatim: setting.label)
                    }
                    .keyboardType(.numbersAndPunctuation)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 80)
                    .onSubmit(commit)
                    .accessibilityIdentifier("catalogue-\(setting.id)")
                    if let unit = setting.unit {
                        Text(verbatim: unit).foregroundStyle(.secondary)
                    }
                    Stepper(
                        value: Binding(
                            get: { number },
                            set: { value in
                                Task { await catalogue.set(setting.id, to: .int(value)) }
                            }),
                        step: Int(setting.step ?? 1)
                    ) {
                        EmptyView()
                    }
                    .labelsHidden()
                }
                .onAppear { draft = number }
                .onChange(of: number) { _, value in draft = value }
            }
        }
    }

    private func commit() {
        guard let draft, draft != number else { return }
        Task { await catalogue.set(setting.id, to: .int(draft)) }
    }
}

/// Text: one line saved on Return, or a longer text with a counter and Save.
private struct CatalogueText: View {
    let catalogue: SettingsCatalogue
    let setting: CatalogueSetting
    @State private var draft = ""
    @State private var loaded = false

    private var stored: String { setting.value?.stringValue ?? "" }

    var body: some View {
        Group {
            if setting.multiline {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: setting.label)
                    TextEditor(text: $draft)
                        .frame(minHeight: 100)
                        .accessibilityIdentifier("catalogue-\(setting.id)")
                    HStack {
                        if let max = setting.maxLength {
                            Text(verbatim: "\(draft.count) / \(max)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(.ui("Save")) { save() }
                            .disabled(draft == stored)
                            .accessibilityIdentifier("catalogue-\(setting.id)-save")
                    }
                }
            } else {
                LabeledContent {
                    TextField(text: $draft) { Text(verbatim: setting.label) }
                        .multilineTextAlignment(.trailing)
                        .onSubmit(save)
                        .submitLabel(.done)
                        .accessibilityIdentifier("catalogue-\(setting.id)")
                } label: {
                    Text(verbatim: setting.label)
                }
            }
        }
        .onAppear {
            guard loaded == false else { return }
            draft = stored
            loaded = true
        }
        .onChange(of: stored) { _, value in draft = value }
    }

    private func save() {
        guard draft != stored else { return }
        Task { await catalogue.set(setting.id, to: .string(draft)) }
    }
}

#endif

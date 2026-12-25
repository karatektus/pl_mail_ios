#if os(iOS)

import JMAPKit
import PLMailCore
import SwiftUI

/// Files from a connected service, to attach (#38): folders open, files are
/// ticked, and the server takes every ticked one into the message. The phone
/// downloads none of them.
///
/// A photo library is a grid of photos instead of a list of names, as on the
/// web: under the day they were taken, with a bar of months down the side.
struct ConnectionPickerSheet: View {
    let connections: Connections
    let accountID: AccountID
    let onAttach: (Connections.Fetched) -> Void

    @State private var browser: ConnectionBrowser
    @State private var thumbnails = ConnectionThumbnails()
    /// How many of the chosen files have been fetched; nil while choosing.
    @State private var fetched: Int?
    @State private var fetching: Task<Void, Never>?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    private var palette: ThemePalette { theme.palette(for: colorScheme) }
    private var source: IntegrationInfo { browser.source }

    init(
        source: IntegrationInfo, connections: Connections, accountID: AccountID,
        onAttach: @escaping (Connections.Fetched) -> Void
    ) {
        self.connections = connections
        self.accountID = accountID
        self.onAttach = onAttach
        _browser = State(
            initialValue: ConnectionBrowser(
                source: source, purpose: .attaching, connections: connections))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if browser.canSearch || browser.searched != nil { searchField }
                if browser.shortcuts.isEmpty == false { shortcuts }
                ConnectionPlaceBar(browser: browser, palette: palette)
                Divider().overlay(palette.line.color)
                listing.frame(maxHeight: .infinity, alignment: .top)
            }
            .background(palette.surface.color)
            .disabled(fetched != nil)
            .overlay { if let fetched { progress(fetched) } }
            .navigationTitle(source.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(.ui("Cancel")) {
                        fetching?.cancel()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(
                        browser.chosen.isEmpty
                            ? .ui("Attach") : .ui("Attach \(browser.chosen.count)")
                    ) { attach() }
                    .disabled(browser.chosen.isEmpty || fetched != nil)
                    .accessibilityIdentifier("connection-attach")
                }
            }
        }
        .interactiveDismissDisabled(browser.chosen.isEmpty == false)
        .task { if browser.entries.isEmpty { browser.start() } }
        .onDisappear {
            browser.stop()
            fetching?.cancel()
        }
    }

    // MARK: - Above the listing

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(palette.inkFaint.color)
            TextField(text: $browser.query) { Text(searchPrompt) }
                .submitLabel(.search)
                .onSubmit { browser.search() }
                .autocorrectionDisabled()
                .accessibilityIdentifier("connection-search")
            if browser.query.isEmpty == false {
                Button {
                    browser.query = ""
                    browser.search()
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(palette.inkFaint.color)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(.ui("Clear the search")))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(palette.sunken.color, in: .capsule)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var searchPrompt: LocalizedStringResource {
        // In People the service looks for a name, not for a photo.
        if browser.isSearchingPeople { return .ui("Search people") }
        return source.isMediaLibrary ? .ui("Search your photos") : .ui("Search \(source.name)")
    }

    private var shortcuts: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                if source.isMediaLibrary {
                    chip(.ui("All photos"), isHere: browser.path.isEmpty) {
                        browser.openShortcut(nil)
                    }
                }
                ForEach(browser.shortcuts) { shortcut in
                    chip(name(of: shortcut), isHere: browser.path.first?.id == shortcut.id) {
                        browser.openShortcut(shortcut)
                    }
                }
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
        .padding(.bottom, 8)
    }

    /// The photo library's own two in the app's language: the server names
    /// them in English.
    private func name(of shortcut: IntegrationEntry) -> LocalizedStringResource {
        switch shortcut.id {
        case "albums": .ui("Albums")
        case "people": .ui("People")
        default: LocalizedStringResource(stringLiteral: shortcut.name)
        }
    }

    private func chip(
        _ title: LocalizedStringResource, isHere: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(isHere ? palette.accent.color : palette.ink.color)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    isHere ? palette.accent.color.opacity(0.14) : palette.sunken.color,
                    in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isHere ? .isSelected : [])
    }

    // MARK: - The listing

    @ViewBuilder
    private var listing: some View {
        if browser.entries.isEmpty {
            ConnectionNote(
                browser: browser,
                empty: browser.searched.map { .ui("Nothing found for “\($0)”.") }
                    ?? .ui("There is nothing here."))
        } else if browser.entries.contains(where: \.isPerson) {
            people
        } else if source.isMediaLibrary, browser.entries.contains(where: { $0.isFolder == false }) {
            HStack(spacing: 0) {
                ConnectionPhotoGrid(
                    browser: browser, connections: connections, thumbnails: thumbnails,
                    palette: palette)
                if browser.months.count > 1, browser.searched == nil {
                    ConnectionMonthBar(
                        months: browser.months, current: browser.month, palette: palette
                    ) { browser.openMonth($0) }
                }
            }
        } else {
            files
        }
    }

    private var files: some View {
        List {
            ForEach(browser.entries) { entry in
                Button {
                    if entry.isFolder { browser.open(entry) } else { browser.toggle(entry) }
                } label: {
                    row(entry)
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .accessibilityAddTraits(browser.isChosen(entry) ? .isSelected : [])
            }
            if browser.hasMore {
                ConnectionNextPage(browser: browser).listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private func row(_ entry: IntegrationEntry) -> some View {
        HStack(spacing: 12) {
            Image(
                systemName: entry.isFolder
                    ? "folder" : AttachmentThumbnailPolicy.symbolName(for: entry.type ?? "")
            )
            .foregroundStyle(palette.inkMuted.color)
            .frame(width: 40, height: 40)
            .background(entry.isFolder ? .clear : palette.sunken.color)
            .overlay {
                if entry.isFolder == false, source.canThumbnail {
                    ConnectionThumbnail(
                        entry: entry, source: source, connections: connections,
                        cache: thumbnails)
                }
            }
            .clipShape(.rect(cornerRadius: 8))
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name).lineLimit(2).truncationMode(.middle)
                if entry.isFolder == false, let size = entry.size {
                    Text(size.formatted(.byteCount(style: .file)))
                        .font(.caption)
                        .foregroundStyle(palette.inkMuted.color)
                }
            }
            Spacer(minLength: 0)
            if entry.isFolder {
                Image(systemName: "chevron.forward")
                    .font(.caption)
                    .foregroundStyle(palette.inkFaint.color)
                    .accessibilityHidden(true)
            } else {
                Image(systemName: browser.isChosen(entry) ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(
                        browser.isChosen(entry) ? palette.accent.color : palette.inkFaint.color
                    )
                    .accessibilityHidden(true)
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private var people: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 16)], spacing: 16) {
                ForEach(browser.entries) { person in
                    Button {
                        browser.open(person)
                    } label: {
                        VStack(spacing: 6) {
                            Color.clear
                                .aspectRatio(1, contentMode: .fit)
                                .overlay {
                                    Image(systemName: "person")
                                        .foregroundStyle(palette.inkFaint.color)
                                }
                                .background(palette.sunken.color)
                                .overlay {
                                    ConnectionThumbnail(
                                        entry: person, source: source, connections: connections,
                                        cache: thumbnails)
                                }
                                .clipShape(.circle)
                            Text(verbatim: person.name).font(.caption).lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
            if browser.hasMore { ConnectionNextPage(browser: browser) }
        }
    }

    // MARK: - Attaching

    private func progress(_ done: Int) -> some View {
        VStack(spacing: 10) {
            ProgressView(value: Double(done), total: Double(max(browser.chosen.count, 1)))
                .frame(width: 180)
            Text(.ui("\(done) of \(browser.chosen.count) attached"))
                .font(.subheadline)
        }
        .padding(20)
        .background(palette.surface.color, in: .rect(cornerRadius: 14))
        .shadow(color: .black.opacity(0.18), radius: 18, y: 6)
        .accessibilityElement(children: .combine)
    }

    private func attach() {
        fetched = 0
        fetching = Task {
            let result = await connections.fetch(
                browser.chosen, from: source, into: accountID
            ) { fetched = $0 }
            guard Task.isCancelled == false else { return }
            onAttach(result)
            dismiss()
        }
    }
}

#endif

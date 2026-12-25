#if os(iOS)

import JMAPKit
import PLMailCore
import SwiftUI

/// Where an attachment goes on a connected service (#38): a folder, an album
/// or a tag, opened where the last one went.
struct SaveToSheet: View {
    /// What is being saved, and to which connection.
    struct Request: Identifiable {
        let attachment: AttachmentSnapshot
        let target: IntegrationInfo

        var id: String { "\(attachment.partID)\n\(target.id)" }
    }

    let request: Request
    let accountID: AccountID
    let connections: Connections
    let onSaved: () -> Void

    @State private var browser: ConnectionBrowser
    @State private var isSaving = false
    @State private var failure: String?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    private var palette: ThemePalette { theme.palette(for: colorScheme) }
    private var target: IntegrationInfo { browser.source }

    init(
        request: Request, accountID: AccountID, connections: Connections,
        onSaved: @escaping () -> Void
    ) {
        self.request = request
        self.accountID = accountID
        self.connections = connections
        self.onSaved = onSaved
        _browser = State(
            initialValue: ConnectionBrowser(
                source: request.target, purpose: .saving, connections: connections))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: request.attachment.displayName)
                        .font(.subheadline)
                        .foregroundStyle(palette.inkMuted.color)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let failure {
                        Text(verbatim: failure)
                            .font(.subheadline)
                            .foregroundStyle(.orange)
                            .accessibilityIdentifier("save-failure")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

                if browser.isFlat == false {
                    ConnectionPlaceBar(browser: browser, palette: palette)
                }
                Divider().overlay(palette.line.color)
                places.frame(maxHeight: .infinity, alignment: .top)
            }
            .background(palette.surface.color)
            .disabled(isSaving)
            .overlay { if isSaving { ProgressView() } }
            .safeAreaInset(edge: .bottom) { saveBar }
            .navigationTitle(Text(.ui("Save to \(target.name)")))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(.ui("Cancel")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(isSaving)
        .task { if target.canAttach, browser.entries.isEmpty { browser.start() } }
        .onDisappear { browser.stop() }
    }

    @ViewBuilder
    private var places: some View {
        // A service that takes files and shows none has nothing to choose from.
        if target.canAttach == false {
            Color.clear
        } else if browser.entries.isEmpty,
            browser.isFlat == false || browser.errorMessage != nil
                || browser.isLoading
        {
            ConnectionNote(browser: browser, empty: .ui("There are no folders in here."))
        } else {
            List {
                if browser.isFlat {
                    choice(nil, title: noneTitle, symbol: "tray")
                }
                ForEach(browser.entries) { place in
                    if browser.isFlat {
                        choice(place, title: nil, symbol: symbol)
                    } else {
                        Button {
                            browser.open(place)
                        } label: {
                            HStack {
                                Label(place.name, systemImage: symbol)
                                Spacer()
                                Image(systemName: "chevron.forward")
                                    .font(.caption)
                                    .foregroundStyle(palette.inkFaint.color)
                                    .accessibilityHidden(true)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.clear)
                    }
                }
                if browser.hasMore {
                    ConnectionNextPage(browser: browser).listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }

    /// An album or a tag: nothing is inside it to open, so the row is the
    /// choice itself.
    private func choice(
        _ place: IntegrationEntry?, title: LocalizedStringResource?, symbol: String
    ) -> some View {
        let id = place?.id ?? ""

        return Button {
            save(to: id)
        } label: {
            HStack {
                Label {
                    if let title { Text(title) } else { Text(verbatim: place?.name ?? "") }
                } icon: {
                    Image(systemName: symbol)
                }
                Spacer()
                if id == target.lastDestination ?? target.defaultDestination ?? "" {
                    Image(systemName: "checkmark")
                        .foregroundStyle(palette.accent.color)
                        .accessibilityLabel(Text(.ui("Used last")))
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
    }

    private var symbol: String {
        switch target.destinationKind {
        case .folder: "folder"
        case .album: "rectangle.stack"
        case .tag: "tag"
        }
    }

    private var noneTitle: LocalizedStringResource {
        target.destinationKind == .tag ? .ui("No tag") : .ui("No album")
    }

    /// "Save here" for a folder. Where the places could not be read, the
    /// connection's own default still can be saved to.
    @ViewBuilder
    private var saveBar: some View {
        let cannotChoose = target.canAttach == false || browser.errorMessage != nil

        if cannotChoose || browser.isFlat == false {
            Button {
                save(to: cannotChoose ? nil : browser.destination)
            } label: {
                Text(cannotChoose ? .ui("Save to the default place") : .ui("Save here"))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(isSaving || (cannotChoose == false && browser.isLoading))
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    private func save(to destination: String?) {
        guard isSaving == false else { return }
        isSaving = true
        failure = nil

        Task {
            failure = await connections.save(
                blobID: request.attachment.blobID, accountID: accountID, to: target,
                destination: destination)
            isSaving = false

            if failure == nil {
                onSaved()
                dismiss()
            }
        }
    }
}

#endif

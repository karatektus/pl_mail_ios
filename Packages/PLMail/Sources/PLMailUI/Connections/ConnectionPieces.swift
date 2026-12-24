#if os(iOS)

import JMAPKit
import PLMailCore
import SwiftUI

extension EnvironmentValues {
    /// The connected services an attachment can be saved to; nil in previews.
    @Entry var connections: Connections?
}

/// A file's preview from its service, over whatever stands in for it: a zip,
/// or a service that has none for this one, keeps its icon.
struct ConnectionThumbnail: View {
    let entry: IntegrationEntry
    let source: IntegrationInfo
    let connections: Connections
    let cache: ConnectionThumbnails

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image = image ?? cache.image(for: entry.id) {
                Image(uiImage: image).resizable().scaledToFill()
            }
        }
        .task(id: entry.id) {
            image = await cache.load(entry, from: source, through: connections)
        }
        .accessibilityHidden(true)
    }
}

/// The previews of one open picker, so scrolling back up asks for none again.
@MainActor
final class ConnectionThumbnails {
    private let images = NSCache<NSString, UIImage>()

    init() { images.countLimit = 600 }

    func image(for id: String) -> UIImage? { images.object(forKey: id as NSString) }

    func load(
        _ entry: IntegrationEntry, from source: IntegrationInfo, through connections: Connections
    ) async -> UIImage? {
        if let known = image(for: entry.id) { return known }
        guard
            let data = await connections.thumbnail(of: entry, in: source),
            let image = await UIImage(data: data)?.byPreparingForDisplay()
        else { return nil }

        images.setObject(image, forKey: entry.id as NSString)
        return image
    }
}

/// Where in the connection the picker is, and the way back: each folder of
/// the path can be tapped.
struct ConnectionPlaceBar: View {
    let browser: ConnectionBrowser
    let palette: ThemePalette

    var body: some View {
        if browser.canGoBack {
            HStack(spacing: 4) {
                Button {
                    browser.back()
                } label: {
                    Image(systemName: "chevron.backward")
                        .frame(width: 36, height: 36)
                        .contentShape(.rect)
                }
                .accessibilityLabel(Text(.ui("Back")))
                .accessibilityIdentifier("connection-back")

                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        Button(browser.source.name) { browser.open(ancestor: nil) }

                        ForEach(browser.path) { folder in
                            separator
                            Button(folder.name) { browser.open(ancestor: folder) }
                        }

                        if let searched = browser.searched {
                            separator
                            Text(.ui("“\(searched)”")).foregroundStyle(palette.ink.color)
                        } else if let month = browser.month {
                            separator
                            Text(month.displayName).foregroundStyle(palette.ink.color)
                        }
                    }
                    .padding(.trailing, 16)
                }
                .scrollIndicators(.hidden)
                .defaultScrollAnchor(.trailing, for: .initialOffset)
                .defaultScrollAnchor(.trailing, for: .sizeChanges)
            }
            .font(.subheadline)
            .buttonStyle(.plain)
            .foregroundStyle(palette.accent.color)
            .padding(.leading, 8)
        }
    }

    private var separator: some View {
        Image(systemName: "chevron.forward")
            .font(.caption2)
            .foregroundStyle(palette.inkFaint.color)
            .accessibilityHidden(true)
    }
}

/// What a listing shows where there is nothing to list.
struct ConnectionNote: View {
    let browser: ConnectionBrowser
    let empty: LocalizedStringResource

    var body: some View {
        if let message = browser.errorMessage {
            VStack(spacing: 12) {
                Text(message).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button(.ui("Try again")) { browser.load() }.buttonStyle(.bordered)
            }
            .padding(24)
            .frame(maxWidth: .infinity)
        } else if browser.isLoading {
            ProgressView().padding(40).frame(maxWidth: .infinity)
        } else {
            Text(empty).foregroundStyle(.secondary).padding(24).frame(maxWidth: .infinity)
        }
    }
}

/// Asks for the next page as it comes into view.
struct ConnectionNextPage: View {
    let browser: ConnectionBrowser

    var body: some View {
        if browser.errorMessage != nil {
            // Not asked for again by itself: a service that is down would be
            // asked for as long as the end of the list is on screen.
            Button(.ui("Try again")) { browser.loadMore() }
                .frame(maxWidth: .infinity)
                .padding()
        } else {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding()
                // By what is listed, not on appearing: a short page leaves this
                // on screen, and it would never appear a second time.
                .task(id: browser.entries.count) { browser.loadMore() }
        }
    }
}

#endif

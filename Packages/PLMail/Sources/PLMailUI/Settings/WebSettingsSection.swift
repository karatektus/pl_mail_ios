#if os(iOS)

import PLMailCore
import SwiftUI

/// The settings that only the web has a page for yet, as links into it
/// (Android #121): the web addresses its pages as `/settings/<slug>`.
struct WebSettingsSection: View {
    let baseURL: URL

    @Environment(\.openURL) private var openURL

    private struct Page: Identifiable {
        let slug: String
        let title: LocalizedStringResource
        let icon: String
        var id: String { slug }
    }

    private var pages: [Page] {
        [
            Page(slug: "profile", title: .ui("Profile and security"), icon: "person"),
            Page(slug: "region", title: .ui("Language and region"), icon: "globe"),
            Page(slug: "accounts", title: .ui("Mail accounts"), icon: "at"),
            Page(slug: "inboxes", title: .ui("Inboxes and tabs"), icon: "tray"),
            Page(slug: "filters", title: .ui("Filters"), icon: "line.3.horizontal.decrease"),
            Page(slug: "mail-search", title: .ui("Search"), icon: "magnifyingglass"),
            Page(slug: "reading", title: .ui("Reading and writing"), icon: "pencil"),
            Page(slug: "calendars", title: .ui("Calendars and contacts"), icon: "calendar"),
            Page(slug: "ai", title: .ui("Assistant"), icon: "sparkles"),
            Page(slug: "integrations", title: .ui("Integrations"), icon: "puzzlepiece.extension"),
        ]
    }

    var body: some View {
        Section {
            ForEach(pages) { page in
                Button {
                    openURL(baseURL.appending(path: "settings/\(page.slug)"))
                } label: {
                    LabeledContent {
                        Image(systemName: "arrow.up.right")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    } label: {
                        Label(page.title, systemImage: page.icon)
                    }
                }
                .foregroundStyle(.primary)
                .accessibilityHint(Text(.ui("Opens plMail on the web")))
            }
        } header: {
            Text(.ui("On the web"))
        } footer: {
            Text(.ui("These settings open in plMail on the web; they apply here too."))
        }
    }
}

#endif

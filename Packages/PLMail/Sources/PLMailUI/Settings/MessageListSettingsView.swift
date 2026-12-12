#if os(iOS)

public import PLMailCore

import JMAPKit
import SwiftUI

/// Settings → Reading and writing → Message list (pl_mail#1128): how rows
/// look, on the web and here. Built from the server's choices, so a key this
/// build does not name is left out rather than guessed at.
struct MessageListSettingsView: View {
    let preferences: ServerPreferences

    /// The keys in the web card's order.
    private static let order = [
        "preview", "attachments", "labels", "date", "star", "unreadEmphasis", "avatars",
        "messageCount", "tabUnreadCount", "sender", "replied", "accountCorner", "layout",
    ]

    /// Drawn on the web only; the phone's one-column row has no place for them.
    private static let webOnly: Set<String> = ["sender", "replied", "accountCorner", "layout"]

    var body: some View {
        Form {
            Section {
                ForEach(keys(webOnly: false), id: \.self, content: row)
            }
            Section {
                ForEach(keys(webOnly: true), id: \.self, content: row)
            } header: {
                Text(.ui("On the web"))
            } footer: {
                Text(.ui("This app's rows have no room for these; they apply in the browser."))
            }
            if let failure = preferences.failure {
                Section { Text(verbatim: failure).foregroundStyle(.red) }
            }
        }
        .navigationTitle(Text(.ui("How rows look")))
        .navigationBarTitleDisplayMode(.inline)
        .task { await preferences.refresh() }
    }

    private func keys(webOnly: Bool) -> [String] {
        Self.order.filter {
            preferences.capability.messageList[$0] != nil && Self.webOnly.contains($0) == webOnly
        }
    }

    @ViewBuilder
    private func row(_ key: String) -> some View {
        let choices = preferences.capability.messageList[key] ?? []
        if choices.allSatisfy({ if case .bool = $0 { true } else { false } }) {
            Toggle(isOn: flag(key)) { Text(Self.name(of: key)) }
                .accessibilityIdentifier("list-\(key)")
        } else {
            Picker(selection: choice(key)) {
                ForEach(choices.compactMap(\.stringValue), id: \.self) { value in
                    Text(Self.name(of: value, in: key)).tag(value)
                }
            } label: {
                Text(Self.name(of: key))
            }
            .accessibilityIdentifier("list-\(key)")
        }
    }

    private func flag(_ key: String) -> Binding<Bool> {
        Binding(
            get: {
                if case .bool(let on) = preferences.current?.messageList[key] { return on }
                return true
            },
            set: { on in Task { await preferences.update { $0.messageList[key] = .bool(on) } } })
    }

    private func choice(_ key: String) -> Binding<String> {
        Binding(
            get: { preferences.current?.messageList[key]?.stringValue ?? "" },
            set: { value in
                Task { await preferences.update { $0.messageList[key] = .string(value) } }
            })
    }

    private static func name(of key: String) -> String {
        switch key {
        case "preview": String(localized: .ui("Preview"))
        case "attachments": String(localized: .ui("Attachments"))
        case "labels": String(localized: .ui("Labels"))
        case "date": String(localized: .ui("Date"))
        case "star": String(localized: .ui("Star"))
        case "unreadEmphasis": String(localized: .ui("Unread mail"))
        case "avatars": String(localized: .ui("Sender avatars"))
        case "messageCount": String(localized: .ui("Number of messages"))
        case "tabUnreadCount": String(localized: .ui("Unread counts on tabs"))
        case "sender": String(localized: .ui("Sender"))
        case "replied": String(localized: .ui("Mark conversations you answered"))
        case "accountCorner": String(localized: .ui("Account colour"))
        case "layout": String(localized: .ui("Layout"))
        default: key
        }
    }

    private static func name(of value: String, in key: String) -> String {
        switch (key, value) {
        case ("preview", "none"), ("attachments", "hidden"), ("labels", "hidden"):
            String(localized: .ui("Hidden"))
        case ("preview", "inline"): String(localized: .ui("After the subject"))
        case ("preview", "one"): String(localized: .ui("One line"))
        case ("preview", "two"): String(localized: .ui("Two lines"))
        case ("attachments", "icon"): String(localized: .ui("Icon"))
        case ("attachments", "chips"): String(localized: .ui("File names"))
        case ("labels", "inline"): String(localized: .ui("Beside the preview"))
        case ("labels", "line"): String(localized: .ui("On their own line"))
        case ("labels", "dots"): String(localized: .ui("As dots"))
        case ("date", "smart"): String(localized: .ui("Short"))
        case ("date", "full"): String(localized: .ui("Full"))
        case ("star", "hover"): String(localized: .ui("Only when set"))
        case ("star", "always"): String(localized: .ui("Always"))
        case ("unreadEmphasis", "subtle"): String(localized: .ui("Subtle"))
        case ("unreadEmphasis", "standard"): String(localized: .ui("Standard"))
        case ("unreadEmphasis", "strong"): String(localized: .ui("Strong"))
        case ("sender", "everyone"): String(localized: .ui("Everyone in the conversation"))
        case ("sender", "latest"): String(localized: .ui("Who wrote last"))
        case ("layout", "wide"): String(localized: .ui("Wide"))
        case ("layout", "fit"): String(localized: .ui("Fit"))
        case ("layout", "stacked"): String(localized: .ui("Stacked"))
        default: value
        }
    }
}

#endif

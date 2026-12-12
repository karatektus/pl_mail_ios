#if os(iOS)

public import PLMailCore

import JMAPKit
import SwiftUI

/// Settings kept on the server (pl_mail#1119): what changes here changes on
/// the web and in every other app.
extension ServerPreferences {
    /// A control's binding: reads the current value, writes through the
    /// server and shows the change at once.
    func binding<Value: Equatable>(
        _ path: WritableKeyPath<Preferences, Value>, then: (@MainActor () async -> Void)? = nil
    ) -> Binding<Value> {
        Binding(
            get: { (self.current ?? Preferences())[keyPath: path] },
            set: { value in
                Task {
                    if await self.update({ $0[keyPath: path] = value }) { await then?() }
                }
            })
    }
}

/// The rows Settings shows for these, when the server has them.
struct ServerPreferencesSection: View {
    let sync: MailSyncService

    var body: some View {
        if sync.preferences.isAvailable {
            Section {
                NavigationLink {
                    ProfileSettingsView(preferences: sync.preferences)
                } label: {
                    Label(.ui("Profile"), systemImage: "person.text.rectangle")
                }
                .accessibilityIdentifier("settings-profile")
                NavigationLink {
                    ReadingSettingsView(sync: sync)
                } label: {
                    Label(.ui("Reading and lists"), systemImage: "list.bullet.rectangle")
                }
                .accessibilityIdentifier("settings-reading")
                NavigationLink {
                    PinSettingsView(preferences: sync.preferences)
                } label: {
                    Label(.ui("Pinned conversations"), systemImage: "pin")
                }
                NavigationLink {
                    AssistantSettingsView(preferences: sync.preferences)
                } label: {
                    Label(.ui("Assistant"), systemImage: "sparkles")
                }
                .accessibilityIdentifier("settings-assistant")
                NavigationLink {
                    SendingEncryptionSettingsView(preferences: sync.preferences)
                } label: {
                    Label(.ui("Encryption when sending"), systemImage: "lock.shield")
                }
            } header: {
                Text(.ui("Everywhere"))
            } footer: {
                Text(
                    .ui(
                        "Kept on your server: a change here shows on the web and in your other apps."
                    ))
            }
        }
    }
}

/// Shown under a screen when the server refused a change.
private struct RefusalFooter: View {
    let preferences: ServerPreferences

    var body: some View {
        if let failure = preferences.failure {
            Text(verbatim: failure).foregroundStyle(.red)
        }
    }
}

struct ProfileSettingsView: View {
    let preferences: ServerPreferences

    @State private var firstName = ""
    @State private var lastName = ""
    @State private var jobTitle = ""
    @State private var phone = ""
    @State private var loaded = false

    private var current: Preferences { preferences.current ?? Preferences() }

    private var isChanged: Bool {
        firstName != current.firstName || lastName != current.lastName
            || jobTitle != (current.jobTitle ?? "") || phone != (current.phone ?? "")
    }

    var body: some View {
        Form {
            Section {
                TextField(String(localized: .ui("First name")), text: $firstName)
                    .textContentType(.givenName).accessibilityIdentifier("profile-first-name")
                TextField(String(localized: .ui("Last name")), text: $lastName)
                    .textContentType(.familyName)
                TextField(String(localized: .ui("Job title")), text: $jobTitle)
                    .textContentType(.jobTitle)
                TextField(String(localized: .ui("Phone")), text: $phone)
                    .textContentType(.telephoneNumber).keyboardType(.phonePad)
            } footer: {
                Text(.ui("What your organisation's signatures fill in for you."))
            }

            Section {
                NavigationLink {
                    TimeZonePicker(preferences: preferences)
                } label: {
                    LabeledContent {
                        Text(verbatim: current.timeZone ?? String(localized: .ui("Server default")))
                    } label: {
                        Text(.ui("Time zone"))
                    }
                }
                Picker(
                    String(localized: .ui("Language on the web")),
                    selection: preferences.binding(\.locale)
                ) {
                    Text(.ui("Server default")).tag(String?.none)
                    ForEach(preferences.capability.locales, id: \.self) { code in
                        Text(verbatim: Self.languageName(code)).tag(String?.some(code))
                    }
                }
            } footer: {
                Text(
                    .ui(
                        "The time zone dates are shown in on the web and in reminders sent by mail. This app follows your device's language."
                    ))
            }

            Section {
                Toggle(
                    String(localized: .ui("Publish my picture via Libravatar")),
                    isOn: preferences.binding(\.publishLibravatar))
            } footer: {
                Text(.ui("Other mail apps can then show your profile picture next to your mail."))
            }

            RefusalFooter(preferences: preferences)
        }
        .navigationTitle(Text(.ui("Profile")))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(.ui("Save")) {
                    Task {
                        await preferences.update {
                            $0.firstName = firstName
                            $0.lastName = lastName
                            $0.jobTitle = jobTitle.isEmpty ? nil : jobTitle
                            $0.phone = phone.isEmpty ? nil : phone
                        }
                    }
                }
                .disabled(
                    isChanged == false || firstName.trimmingCharacters(in: .whitespaces).isEmpty
                )
                .accessibilityIdentifier("profile-save")
            }
        }
        .task {
            await preferences.refresh()
            guard loaded == false else { return }
            loaded = true
            firstName = current.firstName
            lastName = current.lastName
            jobTitle = current.jobTitle ?? ""
            phone = current.phone ?? ""
        }
    }

    static func languageName(_ code: String) -> String {
        if code == "en_PI" { return "Pirate English" }
        let identifier = code.replacingOccurrences(of: "_", with: "-")
        return Locale(identifier: identifier).localizedString(forIdentifier: identifier)?
            .localizedCapitalized ?? code
    }
}

private struct TimeZonePicker: View {
    let preferences: ServerPreferences

    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    private var zones: [String] {
        let all = TimeZone.knownTimeZoneIdentifiers.filter { $0.contains("/") }
        let term = search.trimmingCharacters(in: .whitespaces)
        guard term.isEmpty == false else { return all }
        return all.filter {
            $0.replacingOccurrences(of: "_", with: " ").localizedCaseInsensitiveContains(term)
        }
    }

    var body: some View {
        List {
            if search.isEmpty {
                row(nil, title: String(localized: .ui("Server default")))
                if let device = Optional(TimeZone.current.identifier) {
                    row(device, title: String(localized: .ui("This device's (\(device))")))
                }
            }
            ForEach(zones, id: \.self) { zone in
                row(zone, title: zone.replacingOccurrences(of: "_", with: " "))
            }
        }
        .searchable(text: $search)
        .navigationTitle(Text(.ui("Time zone")))
    }

    private func row(_ zone: String?, title: String) -> some View {
        Button {
            Task {
                await preferences.update { $0.timeZone = zone }
                dismiss()
            }
        } label: {
            HStack {
                Text(verbatim: title).foregroundStyle(.primary)
                Spacer()
                if preferences.current?.timeZone == zone {
                    Image(systemName: "checkmark").foregroundStyle(.tint)
                }
            }
        }
    }
}

struct ReadingSettingsView: View {
    let sync: MailSyncService

    private var preferences: ServerPreferences { sync.preferences }

    /// The usual delays, and whatever was chosen on the web if it is another.
    private var markReadChoices: [Int?] {
        var choices: [Int?] = [0, 3, 5, 10, 30, nil]
        if let current = preferences.current?.markReadAfter, choices.contains(current) == false {
            choices.insert(current, at: choices.count - 1)
        }
        return choices
    }

    var body: some View {
        Form {
            Section {
                Toggle(
                    isOn: preferences.binding(\.conversationView) { await sync.adoptListLayout() }
                ) {
                    Text(.ui("Group mail into conversations"))
                }
                .accessibilityIdentifier("prefs-conversation-view")
                Picker(
                    String(localized: .ui("Conversation order")),
                    selection: preferences.binding(\.newestFirst)
                ) {
                    Text(.ui("Oldest first")).tag(false)
                    Text(.ui("Newest first")).tag(true)
                }
                Picker(
                    String(localized: .ui("Mark as read")),
                    selection: preferences.binding(\.markReadAfter)
                ) {
                    ForEach(markReadChoices, id: \.self) { seconds in
                        Text(Self.markReadTitle(seconds)).tag(seconds)
                    }
                }
                .accessibilityIdentifier("prefs-mark-read")
            } header: {
                Text(.ui("Reading"))
            }

            Section {
                Toggle(
                    String(localized: .ui("Labels under their account")),
                    isOn: preferences.binding(\.labelsByAccount) { await sync.adoptListLayout() })
                Toggle(
                    String(localized: .ui("Show folders among labels")),
                    isOn: preferences.binding(\.foldersInLabels))
                Toggle(
                    String(localized: .ui("Inbox tabs for each account")),
                    isOn: preferences.binding(\.accountInboxTabs))
            } header: {
                Text(.ui("Sidebar"))
            }

            Section {
                Picker(
                    String(localized: .ui("Search results")),
                    selection: preferences.binding(\.searchSort)
                ) {
                    ForEach(preferences.capability.searchSorts, id: \.self) { sort in
                        Text(
                            sort == "relevance"
                                ? String(localized: .ui("Best match first"))
                                : String(localized: .ui("Newest first"))
                        )
                        .tag(sort)
                    }
                }
                Toggle(
                    String(localized: .ui("Offer Delete now beside Trash")),
                    isOn: preferences.binding(\.deleteNowButtons))
                if preferences.capability.messageList.isEmpty == false {
                    NavigationLink {
                        MessageListSettingsView(preferences: preferences)
                    } label: {
                        Text(.ui("How rows look"))
                    }
                    .accessibilityIdentifier("prefs-list-look")
                }
            } header: {
                Text(.ui("Lists"))
            } footer: {
                Text(.ui("Swipe actions are chosen from the list itself and are kept here too."))
            }

            Section {
                Toggle(
                    String(localized: .ui("Fold the original in a forward")),
                    isOn: preferences.binding(\.forwardQuoteFolded))
                Picker(
                    String(localized: .ui("After Send")),
                    selection: preferences.binding(\.sendFeedback)
                ) {
                    ForEach(preferences.capability.sendFeedbacks, id: \.self) { choice in
                        Text(
                            choice == "hold"
                                ? String(localized: .ui("Wait until it is sent"))
                                : String(localized: .ui("Close at once"))
                        )
                        .tag(choice)
                    }
                }
                .accessibilityIdentifier("prefs-send-feedback")
            } header: {
                Text(.ui("Writing"))
            }

            RefusalFooter(preferences: preferences)
        }
        .navigationTitle(Text(.ui("Reading and lists")))
        .navigationBarTitleDisplayMode(.inline)
        .task { await preferences.refresh() }
    }

    static func markReadTitle(_ seconds: Int?) -> String {
        switch seconds {
        case nil: String(localized: .ui("Never"))
        case 0: String(localized: .ui("When opened"))
        case let seconds?: String(localized: .ui("After \(seconds) seconds"))
        }
    }
}

struct PinSettingsView: View {
    let preferences: ServerPreferences

    private var durationChoices: [Int?] {
        var choices: [Int?] = [nil, 1, 3, 7, 14, 30]
        if let current = preferences.current?.pinDurationDays, choices.contains(current) == false {
            choices.append(current)
        }
        return choices
    }

    var body: some View {
        Form {
            Section {
                Picker(
                    String(localized: .ui("Keep pinned")),
                    selection: preferences.binding(\.pinDurationDays)
                ) {
                    ForEach(durationChoices, id: \.self) { days in
                        if let days {
                            Text(.ui("\(days) days")).tag(Int?.some(days))
                        } else {
                            Text(.ui("Until unpinned")).tag(Int?.none)
                        }
                    }
                }
                Toggle(
                    String(localized: .ui("Stay pinned when moved")),
                    isOn: preferences.binding(\.pinKeepOnMove))
                Stepper(
                    value: preferences.binding(\.pinReminderAt),
                    in: 0...preferences.capability.pinReminderMax
                ) {
                    LabeledContent {
                        Text(
                            verbatim: preferences.current?.pinReminderAt == 0
                                ? String(localized: .ui("Off"))
                                : "\(preferences.current?.pinReminderAt ?? 20)")
                    } label: {
                        Text(.ui("Remind me at this many pins"))
                    }
                }
            } footer: {
                Text(
                    .ui("A long list of pins stops standing out; the reminder suggests tidying up.")
                )
            }
            RefusalFooter(preferences: preferences)
        }
        .navigationTitle(Text(.ui("Pinned conversations")))
        .navigationBarTitleDisplayMode(.inline)
        .task { await preferences.refresh() }
    }
}

struct SendingEncryptionSettingsView: View {
    let preferences: ServerPreferences

    var body: some View {
        Form {
            Section {
                Toggle(
                    String(localized: .ui("Hide the subject of encrypted mail")),
                    isOn: preferences.binding(\.protectSubject))
                Toggle(
                    String(localized: .ui("Refuse to send when not every recipient can decrypt")),
                    isOn: preferences.binding(\.blockPartialEncryption))
                Toggle(
                    String(localized: .ui("Sign mail that is not encrypted")),
                    isOn: preferences.binding(\.signPlainMail))
            } header: {
                Text(.ui("Encrypted mail"))
            }
            Section {
                Toggle(
                    String(localized: .ui("Announce my key in every mail (Autocrypt)")),
                    isOn: preferences.binding(\.autocryptHeader))
                Toggle(
                    String(localized: .ui("Attach my public key")),
                    isOn: preferences.binding(\.attachPublicKey))
                Toggle(
                    String(localized: .ui("Look up recipients' keys on key servers")),
                    isOn: preferences.binding(\.lookUpKeyServers))
            } header: {
                Text(.ui("Keys"))
            } footer: {
                Text(
                    .ui(
                        "Used when mail is sent from the web; this app follows them where it offers the same."
                    ))
            }
            RefusalFooter(preferences: preferences)
        }
        .navigationTitle(Text(.ui("Encryption when sending")))
        .navigationBarTitleDisplayMode(.inline)
        .task { await preferences.refresh() }
    }
}

#endif

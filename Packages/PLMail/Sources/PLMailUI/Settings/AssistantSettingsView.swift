#if os(iOS)

public import PLMailCore

import JMAPKit
import SwiftUI

/// Settings → Assistant (pl_mail#1126), Settings → Search's "search by
/// meaning" included: the person's own switch per feature, and what they tell
/// the assistant. A feature the installation does not offer is shown off and
/// cannot be switched on; texts are saved with Save and the server refuses
/// one that is too long, in its own words.
struct AssistantSettingsView: View {
    let preferences: ServerPreferences

    @State private var aboutMe = ""
    @State private var instructions = ""
    @State private var isLoaded = false

    private var capability: PreferencesCapability { preferences.capability }
    private var current: Preferences { preferences.current ?? Preferences() }

    /// The features this app knows how to name, in the web's order.
    private static let features: [(key: String, name: LocalizedStringResource)] = [
        ("search", .ui("Search by meaning")),
        ("categorise", .ui("Sorting into tabs")),
        ("writing_help", .ui("Writing help")),
        ("summary", .ui("Conversation summaries")),
        ("contact_help", .ui("Help with contacts")),
        ("translation", .ui("Translation")),
    ]

    var body: some View {
        Form {
            Section {
                ForEach(Self.features, id: \.key) { feature in
                    let offered = capability.assistantFeatures.contains(feature.key)
                    Toggle(isOn: featureBinding(feature.key, offered: offered)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(feature.name)
                            if offered == false {
                                Text(.ui("Switched off by your administrator"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .disabled(offered == false)
                    .accessibilityIdentifier("assistant-\(feature.key)")
                }
            } header: {
                Text(.ui("Features"))
            }

            Section {
                Picker(selection: preferences.binding(\.assistantReplyContext)) {
                    ForEach(capability.assistantReplyContexts, id: \.self) { context in
                        Text(Self.contextName(context)).tag(context)
                    }
                } label: {
                    Text(.ui("Writing help reads"))
                }
                .accessibilityIdentifier("assistant-reply-context")
                Picker(selection: preferences.binding(\.assistantTranslateInto)) {
                    Text(.ui("My language")).tag(String?.none)
                    ForEach(capability.translationLanguages, id: \.self) { code in
                        Text(verbatim: Locale.current.localizedString(forIdentifier: code) ?? code)
                            .tag(String?.some(code))
                    }
                } label: {
                    Text(.ui("Translate into"))
                }
            }

            textSection(
                text: $aboutMe, max: capability.assistantAboutMeMax, id: "assistant-about-me",
                header: .ui("About you"),
                footer: .ui("What the assistant should know about you when it helps you write."))
            textSection(
                text: $instructions, max: capability.assistantInstructionsMax,
                id: "assistant-instructions", header: .ui("Your instructions"),
                footer: .ui("How the assistant should write for you."))

            if let failure = preferences.failure {
                Section {
                    Text(verbatim: failure).foregroundStyle(.red)
                        .accessibilityIdentifier("assistant-failure")
                }
            }
        }
        .navigationTitle(Text(.ui("Assistant")))
        .toolbar {
            Button(String(localized: .ui("Save"))) {
                let about = aboutMe
                let own = instructions
                Task {
                    await preferences.update {
                        $0.assistantAboutMe = about
                        $0.assistantInstructions = own
                    }
                }
            }
            .disabled(
                aboutMe == current.assistantAboutMe
                    && instructions == current.assistantInstructions
            )
            .accessibilityIdentifier("assistant-save")
        }
        .task {
            await preferences.refresh()
            if isLoaded == false {
                isLoaded = true
                aboutMe = current.assistantAboutMe
                instructions = current.assistantInstructions
            }
        }
    }

    private func textSection(
        text: Binding<String>, max: Int, id: String, header: LocalizedStringResource,
        footer: LocalizedStringResource
    ) -> some View {
        Section {
            TextEditor(text: text)
                .frame(minHeight: 90)
                .accessibilityIdentifier(id)
        } header: {
            Text(header)
        } footer: {
            let count = text.wrappedValue.count
            let note = String(localized: footer)
            Text(.ui("\(count) of \(max) characters. \(note)"))
        }
    }

    /// A feature's own switch; one the installation does not offer reads off.
    private func featureBinding(_ key: String, offered: Bool) -> Binding<Bool> {
        Binding(
            get: { offered && (current.assistantFeatures[key] ?? true) },
            set: { on in Task { await preferences.update { $0.assistantFeatures[key] = on } } })
    }

    private static func contextName(_ context: String) -> String {
        switch context {
        case "none": String(localized: .ui("Nothing but what I write"))
        case "message": String(localized: .ui("The message I answer"))
        case "thread": String(localized: .ui("The whole conversation"))
        default: context
        }
    }
}

#endif

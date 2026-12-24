#if os(iOS)

import PLMailCore
import SwiftUI

/// "Help me write": the tasks the server offers, this attempt's instructions,
/// and the answer, which goes into the message only when told to (#25).
struct WritingHelpSheet: View {
    @Bindable var help: WritingHelp
    let onAccept: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @State private var showsNote = false

    private var palette: ThemePalette { theme.palette(for: colorScheme) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    tasks
                    instructions
                    if let answer = help.answer { suggestion(answer) }
                    decisions
                    Text(.ui("Written by a model. Read it before you send it."))
                        .font(.caption)
                        .foregroundStyle(palette.inkMuted.color)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(palette.surface.color)
            .navigationTitle(Text(.ui("Help me write")))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(.ui("Close"), systemImage: "xmark") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        // Nothing would read the answer of a model still writing.
        .onDisappear { help.reset() }
    }

    private var tasks: some View {
        ChipFlow(spacing: 8) {
            ForEach(help.tasks, id: \.self) { task in
                let isChosen = help.task == task
                Button {
                    ask(for: task)
                } label: {
                    Text(verbatim: Self.name(of: task))
                        .font(.subheadline)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(
                            isChosen ? AssistantLook.violet.opacity(0.14) : palette.sunken.color,
                            in: .rect(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .disabled(help.answer?.isRunning == true)
                .accessibilityAddTraits(isChosen ? .isSelected : [])
                .accessibilityIdentifier("writing-task-\(task)")
            }
        }
    }

    private var instructions: some View {
        DisclosureGroup(isExpanded: $showsNote) {
            VStack(alignment: .leading, spacing: 6) {
                TextField(
                    text: $help.note,
                    prompt: Text(
                        .ui(
                            "e.g. Keep it to three sentences and never open with “I hope this finds you well”."
                        )),
                    axis: .vertical
                ) {
                    Text(.ui("How you want to be written for"))
                }
                .lineLimit(2...6)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("writing-note")

                Text(
                    .ui("For this message only. A lasting one is kept in Settings, Assistant.")
                )
                .font(.caption)
                .foregroundStyle(palette.inkMuted.color)
            }
            .padding(.top, 8)
        } label: {
            Text(.ui("Instructions")).font(.subheadline)
        }
    }

    @ViewBuilder
    private func suggestion(_ answer: AssistantAnswer) -> some View {
        if answer.status == .failed, answer.text.isEmpty {
            Text(failure(answer.failure))
                .font(.subheadline)
                .foregroundStyle(palette.danger.color)
                .accessibilityIdentifier("writing-failure")
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text(.ui("Suggested text, not yet in your message"))
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(palette.inkMuted.color)

                AssistantSheet(mark: .ui("AI draft")) {
                    if answer.text.isEmpty == false {
                        Text(verbatim: answer.text)
                            .font(.body)
                            .foregroundStyle(palette.ink.color)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("writing-text")
                    }
                    if answer.isRunning {
                        AssistantProgress(
                            text: answer.isWaiting
                                ? .ui(
                                    "The first request after a while takes about fifteen seconds while the model loads."
                                ) : .ui("Writing…"))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var decisions: some View {
        if help.answer?.isRunning == true {
            Button(.ui("Stop")) { help.stop() }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("writing-stop")
        } else if let task = help.task {
            // Wrapping: "Meinen Text ersetzen" and "Erneut versuchen" do not
            // fit beside each other on a phone.
            ChipFlow(spacing: 8) {
                if help.hasText {
                    Button(help.replacesDraft ? .ui("Replace my text") : .ui("Insert")) {
                        onAccept()
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("writing-accept")
                }
                Button(.ui("Try again")) { ask(for: task) }
                    .buttonStyle(.bordered)
                Button(.ui("Discard")) { help.reset() }
                    .buttonStyle(.bordered)
            }
        }
    }

    private func ask(for task: String) {
        Task { await help.ask(for: task) }
    }

    private func failure(_ kind: String?) -> LocalizedStringResource {
        switch kind {
        case "empty", "tooShort":
            .ui("Write something first, or reply to a message, so there is something to work from.")
        default: assistantFailure(kind, fallback: .ui("The request could not be sent."))
        }
    }

    /// A task added on the server after this app shows by its own name, which
    /// beats hiding it.
    private static func name(of task: String) -> String {
        switch task {
        case "reply": String(localized: .ui("Draft a reply"))
        case "shorten": String(localized: .ui("Make it shorter"))
        case "formal": String(localized: .ui("Make it more formal"))
        case "proofread": String(localized: .ui("Fix spelling and grammar"))
        default: task
        }
    }
}

#endif

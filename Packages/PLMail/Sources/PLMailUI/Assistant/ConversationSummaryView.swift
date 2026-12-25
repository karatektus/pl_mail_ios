#if os(iOS)

import PLMailCore
import SwiftUI

/// The conversation's summary under its subject: an offer while there is none,
/// then the model's words on their sheet (#25).
struct ConversationSummaryView: View {
    let summary: AssistantAnswer?
    /// Whether the whole of a long conversation is being read.
    let isReadingAll: Bool
    let onSummarise: (_ all: Bool) -> Void
    let onStop: () -> Void

    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    private var palette: ThemePalette { theme.palette(for: colorScheme) }

    var body: some View {
        if let summary {
            if summary.status == .failed {
                failure(summary)
            } else {
                AssistantSheet(mark: .ui("AI summary")) { sheet(summary) }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("summary")
            }
        } else {
            Button {
                onSummarise(false)
            } label: {
                AssistantLabel(title: .ui("Summarise this conversation"))
                    .font(.footnote)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .overlay(Capsule().strokeBorder(palette.line.color))
                    .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("summarise")
        }
    }

    private func failure(_ summary: AssistantAnswer) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(
                summary.failure == "tooShort"
                    ? .ui("One message. There is nothing to summarise.")
                    : assistantFailure(
                        summary.failure, fallback: .ui("The summary could not be written."))
            )
            .foregroundStyle(palette.danger.color)
            .accessibilityIdentifier("summary-failure")

            Button(.ui("Summarise again")) { onSummarise(false) }
        }
        .font(.footnote)
    }

    @ViewBuilder
    private func sheet(_ summary: AssistantAnswer) -> some View {
        HStack {
            Text(.ui("Summary"))
                .font(.subheadline.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if summary.isRunning {
                Button(.ui("Stop"), action: onStop)
                    .font(.footnote.weight(.medium))
                    .accessibilityIdentifier("summary-stop")
            }
        }

        if summary.isRunning { AssistantProgress(text: progress(summary)) }

        if summary.text.isEmpty == false {
            Text(verbatim: summary.text)
                .font(.subheadline)
                .foregroundStyle(palette.ink.color)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("summary-text")
        }

        if summary.status == .done {
            Group {
                if summary.isStale {
                    Text(.ui("The conversation has changed since this was written."))
                }
                if summary.isPartial {
                    Text(
                        .ui(
                            "This conversation was too long to send in full, so the summary was written from part of it."
                        ))
                }
                Text(.ui("Written by a model from the messages below. Read them if it matters."))
            }
            .font(.caption)
            .foregroundStyle(palette.inkMuted.color)
            .fixedSize(horizontal: false, vertical: true)

            Button(.ui("Summarise again")) { onSummarise(false) }
                .font(.footnote.weight(.medium))

            if summary.isPartial, summary.isWhole == false {
                Button {
                    onSummarise(true)
                } label: {
                    Text(
                        .ui(
                            "Summarise the whole conversation instead — slower, and it asks more of the model host."
                        )
                    )
                    .multilineTextAlignment(.leading)
                }
                .font(.footnote)
                .accessibilityIdentifier("summarise-all")
            }
        }
    }

    private func progress(_ summary: AssistantAnswer) -> LocalizedStringResource {
        guard summary.isWaiting else { return .ui("Summarising…") }
        return isReadingAll
            ? .ui(
                "Reading the whole conversation. This can take several minutes on a long thread, and nothing appears until it has finished reading."
            )
            : .ui(
                "The first request after a while takes about a minute while the model loads and reads the conversation."
            )
    }
}

#endif

#if os(iOS)

import PLMailCore
import SwiftUI

/// What one message's card needs to offer its translation (#25).
struct MessageTranslation {
    /// Nil until it was asked for.
    var answer: AssistantAnswer?
    var isShown: Bool
    /// What it is translated into, by name.
    var target: String
    var onOriginal: () -> Void
    var onTranslate: () -> Void

    /// A language as the app's own language names it, for a label: "French",
    /// "Französisch".
    static func name(of tag: String) -> String {
        let locale = Locale(identifier: appLanguage)
        let name = locale.localizedString(forIdentifier: tag) ?? tag
        return name.prefix(1).capitalized(with: locale) + name.dropFirst()
    }

    /// The language the app is shown in, which need not be the phone's.
    static var appLanguage: String { Bundle.main.preferredLocalizations.first ?? "en" }
}

/// "Original · French | ✦ English · AI", under the sender. The switch itself
/// says which is on screen, so nothing beside it has to.
struct TranslationSwitch: View {
    let translation: MessageTranslation

    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    private var palette: ThemePalette { theme.palette(for: colorScheme) }

    var body: some View {
        HStack(spacing: 2) {
            segment(
                isOn: translation.isShown == false, fill: AnyShapeStyle(palette.raised.color),
                ink: palette.ink.color, action: translation.onOriginal
            ) {
                if let from = translation.answer?.details?.fromLabel, from.isEmpty == false {
                    Text(.ui("Original · \(from)"))
                } else {
                    Text(.ui("Original"))
                }
            }
            .accessibilityIdentifier("translation-original")

            segment(
                isOn: translation.isShown, fill: AnyShapeStyle(AssistantLook.gradient),
                ink: .white, action: translation.onTranslate
            ) {
                HStack(spacing: 4) {
                    Text(verbatim: AssistantLook.sparkle).accessibilityHidden(true)
                    Text(.ui("\(translation.target) · AI"))
                }
            }
            .accessibilityIdentifier("translation-show")
        }
        .padding(3)
        .background(palette.ink.color.opacity(0.06), in: .rect(cornerRadius: 9))
    }

    private func segment(
        isOn: Bool, fill: AnyShapeStyle, ink: Color, action: @escaping () -> Void,
        @ViewBuilder label: () -> some View
    ) -> some View {
        Button(action: action) {
            label()
                .font(.caption.weight(isOn ? .semibold : .regular))
                .foregroundStyle(isOn ? ink : palette.inkMuted.color)
                .lineLimit(1)
                .padding(.horizontal, 11)
                .frame(minHeight: 28)
                .background(isOn ? fill : AnyShapeStyle(.clear), in: .rect(cornerRadius: 7))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The translation in place of the message, with what the web says under it:
/// that it is not the original, and what was left out.
struct TranslationView: View {
    let translation: MessageTranslation

    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    private var palette: ThemePalette { theme.palette(for: colorScheme) }
    private var answer: AssistantAnswer { translation.answer ?? AssistantAnswer() }

    var body: some View {
        if answer.status == .failed {
            VStack(alignment: .leading, spacing: 6) {
                Text(
                    answer.failure == "empty"
                        ? .ui("There is no text in this message to translate.")
                        : assistantFailure(
                            answer.failure,
                            fallback: .ui("The message could not be translated."))
                )
                .foregroundStyle(palette.danger.color)
                .accessibilityIdentifier("translation-failure")

                Button(.ui("Translate again"), action: translation.onTranslate)
            }
            .font(.footnote)
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            AssistantSheet(mark: .ui("AI translation")) { sheet }
        }
    }

    @ViewBuilder
    private var sheet: some View {
        if answer.isRunning {
            AssistantProgress(
                text: answer.isWaiting
                    ? .ui("The first request after a while waits for the model to load.")
                    : .ui("Translating into \(translation.target)…"))
        }

        if answer.status == .done, answer.details?.alreadyInTarget == true {
            Text(
                .ui(
                    "This message is already in \(translation.target). There is nothing to translate."
                )
            )
            .font(.subheadline)
            .foregroundStyle(palette.inkMuted.color)
            .accessibilityIdentifier("translation-text")
        } else {
            if answer.text.isEmpty == false {
                FoundText(
                    text: answer.text, ranges: [], currentOccurrence: nil, linksAddresses: true
                )
                .environment(
                    \.openURL,
                    OpenURLAction { url in
                        MessageLink.open(url)
                        return .handled
                    }
                )
                .font(.body)
                .foregroundStyle(palette.ink.color)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("translation-text")
            }

            if answer.status == .done { notes }
        }
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let from = answer.details?.fromLabel, from.isEmpty == false {
                Text(.ui("Translated from \(from) by AI. This is not the original text."))
            } else {
                Text(.ui("Translated by AI. This is not the original text."))
            }
            if answer.isPartial {
                Text(.ui("This message is long, so only its beginning was translated."))
            }
            if answer.details?.leavesOutQuote == true {
                Text(
                    .ui(
                        "The quoted earlier messages were left out; they can be translated on their own."
                    ))
            }
            if answer.isStale {
                Text(.ui("The message has changed since this was translated."))
            }
        }
        .font(.caption)
        .foregroundStyle(palette.inkMuted.color)
        .fixedSize(horizontal: false, vertical: true)
    }
}

#endif

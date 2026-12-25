#if os(iOS)

import SwiftUI

/// How a model's words look, as on the web (pl_mail#713): violet into blue,
/// which nothing else in plMail uses, so it means only "a model made this".
///
/// Fixed rather than taken from the palette for the same reason: it is the one
/// mark that has to be the same whatever theme somebody picked.
enum AssistantLook {
    static let violet = Color(red: 0.545, green: 0.361, blue: 0.965)
    static let blue = Color(red: 0.231, green: 0.510, blue: 0.965)

    static var gradient: LinearGradient {
        LinearGradient(colors: [violet, blue], startPoint: .leading, endPoint: .trailing)
    }

    static let sparkle = "✦"
}

/// "✦ Summarise this conversation": something that asks a model.
struct AssistantLabel: View {
    let title: LocalizedStringResource

    var body: some View {
        HStack(spacing: 5) {
            Text(verbatim: AssistantLook.sparkle).accessibilityHidden(true)
            Text(title)
        }
        .fontWeight(.semibold)
        .foregroundStyle(AssistantLook.gradient)
    }
}

/// A model's text on the sheet the web lays over a mail: a dashed violet edge,
/// a faint wash, and what it is as a mark in the lower corner.
struct AssistantSheet<Content: View>: View {
    /// "AI summary", "AI translation".
    let mark: LocalizedStringResource
    @ViewBuilder let content: Content

    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            content

            // On a line of its own: behind the last words or a button a mark
            // is in the way of reading them.
            HStack(spacing: 4) {
                Text(verbatim: AssistantLook.sparkle).accessibilityHidden(true)
                Text(mark)
            }
            .font(.caption.weight(.bold))
            .foregroundStyle(AssistantLook.gradient)
            .opacity(0.75)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            Rectangle()
                .fill(theme.palette(for: colorScheme).raised.color)
                .overlay(
                    LinearGradient(
                        colors: [
                            AssistantLook.violet.opacity(0.07), AssistantLook.blue.opacity(0.04),
                        ], startPoint: .top, endPoint: .bottom)
                )
                .overlay(
                    Rectangle().strokeBorder(
                        AssistantLook.violet.opacity(0.5),
                        style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        }
    }
}

/// That a model is at work, in words: it may be silent for half a minute, and
/// a spinner alone reads as something that hangs.
struct AssistantProgress: View {
    let text: LocalizedStringResource

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            ProgressView()
                .controlSize(.mini)
                .tint(AssistantLook.violet)
                .accessibilityHidden(true)
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// Why there is no answer, in the web's words. The server names the kind;
/// `fallback` is for one this app does not know.
func assistantFailure(
    _ kind: String?, fallback: LocalizedStringResource
) -> LocalizedStringResource {
    switch kind {
    case "timeout": .ui("The model host took too long to answer.")
    case "unreachable": .ui("The model host could not be reached.")
    case "offline": .ui("Your server could not be reached.")
    case "http_404":
        .ui(
            "The model host does not have the writing model. An administrator has to pull it first."
        )
    case "http_status", "refused": .ui("The model host refused the request.")
    case "no_answer", "bad_response": .ui("The model gave no answer.")
    case "forbidden": .ui("This is switched off.")
    case "encrypted":
        .ui(
            "This message was encrypted, and its account keeps the decrypted text from the assistant."
        )
    default: fallback
    }
}

#endif

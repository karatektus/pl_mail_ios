#if os(iOS)

import JMAPKit
import SwiftUI

/// The emoji under a message (#18, pl_mail#1151), and the way to add one.
///
/// Draws nothing for a message without reactions that the user may not react
/// to — every message while "Send reactions" is off, its default — so someone
/// who never asked for reactions sees only the ones people send them.
///
/// Whether reacting is offered is the server's `canReact` alone; the app adds
/// no rule of its own, not even Gmail's limits.
struct MessageReactionsView: View {
    let chips: [ReactionChip]
    let canReact: Bool
    let onReact: (String) -> Void

    @State private var asksForOther = false
    @State private var other = ""

    var body: some View {
        if chips.isEmpty == false || canReact {
            ChipFlow(spacing: 6) {
                ForEach(chips, id: \.emoji) { chip in
                    chipView(chip)
                }

                if canReact { addButton }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .alert(Text(.ui("React with any emoji")), isPresented: $asksForOther) {
                TextField(String(localized: .ui("Pick one from the keyboard")), text: $other)
                Button(.ui("React")) {
                    let emoji = other.trimmingCharacters(in: .whitespacesAndNewlines)
                    other = ""
                    if emoji.isEmpty == false { onReact(emoji) }
                }
                Button(.ui("Cancel"), role: .cancel) { other = "" }
            }
        }
    }

    /// One emoji and how many chose it. A tap sends the same emoji, when the
    /// user may react and has not already; a long press names who chose it.
    /// The user's own cannot be taken back in Gmail, so it only names.
    private func chipView(_ chip: ReactionChip) -> some View {
        let people = chip.people + (chip.mine ? [String(localized: .ui("You"))] : [])

        return Button {
            if canReact && chip.mine == false { onReact(chip.emoji) }
        } label: {
            HStack(spacing: 4) {
                Text(chip.emoji)
                if chip.count > 1 {
                    Text(chip.count, format: .number)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(chip.mine ? Color.accentColor : .secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                Capsule().fill(
                    chip.mine ? Color.accentColor.opacity(0.15) : Color(.secondarySystemFill))
            )
            .overlay(
                Capsule().strokeBorder(
                    chip.mine ? Color.accentColor : Color(.separator), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            ForEach(people, id: \.self) { name in
                Text(name)
            }
        }
        .accessibilityLabel(Text("\(chip.emoji), \(people.formatted(.list(type: .and)))"))
    }

    /// The web's quick picks, and "More" for any other: a field the keyboard's
    /// own emoji panel fills. The server turns away anything that is not
    /// exactly one emoji, in a sentence the reader shows.
    private var addButton: some View {
        Menu {
            // One row, as the web's quick picks are, rather than a list of six.
            ControlGroup {
                ForEach(Self.quick, id: \.self) { emoji in
                    Button(emoji) { onReact(emoji) }
                }
            }
            .controlGroupStyle(.palette)
            Button(.ui("More…"), systemImage: "face.smiling") { asksForOther = true }
        } label: {
            Image(systemName: "face.smiling")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .overlay(Capsule().strokeBorder(Color(.separator), lineWidth: 1))
                .accessibilityLabel(Text(.ui("Add a reaction")))
        }
    }

    /// The web's quick picks, in its order (pl_mail#1151).
    private static let quick = ["👍", "❤️", "😂", "😮", "😢", "🙏"]
}

#endif

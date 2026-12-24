#if os(iOS)

import JMAPKit
import PLMailCore
import SwiftUI

/// When a conversation counts as open by somebody: which one, and whether the
/// app is in front. The identity of the task that says so.
struct BeingHere: Hashable {
    var threadID: String?
    var isActive: Bool
}

/// "Assign", or whom the conversation is given to, as something to press
/// where the user may change it.
struct AssigneeMenu: View {
    let assignment: ConversationAssignment
    let onAssign: (String?) -> Void

    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    private var palette: ThemePalette { theme.palette(for: colorScheme) }

    var body: some View {
        if assignment.choices.isEmpty {
            chip
        } else {
            Menu {
                Picker(.ui("Assign this conversation"), selection: choice) {
                    ForEach(assignment.choices) { person in
                        Text(verbatim: person.name).tag(String?.some(person.id))
                    }
                }
                .pickerStyle(.inline)

                if assignment.assigneeID != nil {
                    Button(.ui("Assign to nobody")) { onAssign(nil) }
                }
            } label: {
                chip
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text(.ui("Assign this conversation")))
            .accessibilityIdentifier("assignee")
        }
    }

    private var choice: Binding<String?> {
        Binding(
            get: { assignment.assigneeID },
            set: { if $0 != assignment.assigneeID { onAssign($0) } })
    }

    private var chip: some View {
        Label {
            Text(verbatim: text).lineLimit(1)
        } icon: {
            Image(systemName: symbol)
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(assignment.isLost ? palette.warning.color : palette.inkMuted.color)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(palette.inkMuted.color.opacity(0.1), in: Capsule())
        .contentShape(.capsule)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spoken))
    }

    private var symbol: String {
        if assignment.isLost { return "exclamationmark.triangle" }
        return assignment.assigneeID == nil ? "person.badge.plus" : "person"
    }

    private var text: String {
        guard assignment.assigneeID != nil else { return String(localized: .ui("Assign")) }
        let lost = String(localized: .ui("no access"))
        guard let name = assignment.name else { return lost }
        return assignment.isLost ? "\(name) · \(lost)" : name
    }

    /// A name alone would not say what the person is to the conversation.
    private var spoken: String {
        assignment.assigneeID == nil ? text : String(localized: .ui("Assigned to \(text)"))
    }
}

/// One line for each other person who has the conversation open, read out
/// when it appears.
struct PresenceLines: View {
    let others: [ThreadPresence]

    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    private var palette: ThemePalette { theme.palette(for: colorScheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(others) { person in
                HStack(spacing: 8) {
                    Circle()
                        .fill(palette.success.color)
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                    Text(verbatim: sentence(person))
                        .font(.footnote)
                        .foregroundStyle(palette.ink.color)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.success.color.opacity(0.12), in: .rect(cornerRadius: 10))
            }
        }
        .onChange(of: others, initial: true) { old, new in
            for person in new where old.contains(person) == false || old == new {
                AccessibilityNotification.Announcement(sentence(person)).post()
            }
        }
    }

    private func sentence(_ person: ThreadPresence) -> String {
        person.state == .replying
            ? String(
                localized: .ui(
                    "\(person.name) is writing a reply right now. Check before you answer too."))
            : String(localized: .ui("\(person.name) is reading this conversation."))
    }
}

/// "Started by Ana · last edited by Ben" on a draft, "Answered by Ana, as the
/// mailbox" on a message that was sent.
///
/// - Parameters:
///   - writers: The server's word on it.
///   - people: The mailbox's people, for the names.
///   - isDraft: Whether it is still being written.
/// - Returns: Nil for mail that came in, and for a writer the mailbox no
///   longer names.
func writersLine(_ writers: EmailWriters?, people: [Teammate], isDraft: Bool) -> String? {
    guard let writers else { return nil }
    let name = { (id: String?) in people.first { $0.id == id }?.name }
    let sentBy = name(writers.sentBy)

    if isDraft == false {
        guard let sentBy else { return nil }
        return writers.onBehalf
            ? String(
                localized: .ui(
                    "Answered by \(sentBy), on behalf of the mailbox · only members see this"))
            : String(
                localized: .ui("Answered by \(sentBy), as the mailbox · only members see this"))
    }

    let starterID = writers.startedBy ?? writers.sentBy
    guard let starter = name(starterID) else { return nil }
    let started = String(localized: .ui("Started by \(starter)"))
    guard let sentBy, writers.sentBy != starterID else { return started }

    return started + " · " + String(localized: .ui("last edited by \(sentBy)"))
}

#endif

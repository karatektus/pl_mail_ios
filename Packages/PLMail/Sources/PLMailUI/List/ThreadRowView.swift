#if os(iOS)

public import PLMailCore

import SwiftUI

/// One conversation in a list.
///
/// A single state-driven component, mirroring the web UI's `_thread_row`:
/// every affordance keys off the thread's state rather than there being a
/// read row and an unread row. That is what keeps the two clients looking
/// like the same product as the states multiply.
///
/// Three columns, in the order the eye uses them: who (avatar, scannable
/// without reading), what (sender, subject, snippet), and when plus state.
///
/// Everything that is a fact *about* the conversation rather than its content
/// — the date, an attachment, a star, unread — is gathered into one trailing
/// column instead of being scattered through the text. Scanning a list for
/// "which of these is still unread" then means running the eye down a single
/// narrow strip, rather than looking in a different place on each row.
public struct ThreadRowView: View {
    /// Which account a row arrived in, in a unified feed.
    ///
    /// The colour is seeded on the account's key rather than its display name,
    /// so renaming a mailbox in plMail does not recolour every row it owns.
    public struct AccountTag: Equatable, Sendable {
        let name: String
        let key: String

        public init(name: String, key: String) {
            self.name = name
            self.key = key
        }
    }

    let thread: ListRow
    /// Shown only in a unified feed, where "which mailbox is this from?"
    /// is a real question. In a single-account list it is noise.
    let account: AccountTag?
    /// Absent in previews and in any list where starring is not offered; the
    /// star then falls back to an indicator.
    var onToggleStar: (() -> Void)?
    var isSelected = false
    /// Drawn by the row rather than through `listRowBackground`, which fills
    /// the whole row rectangle and ignores any inset applied to it — so the
    /// highlight would run to the pane's edge and square off its corner.
    var isOpen = false
    /// Where the keyboard is, which on a collapsed layout is not the same as
    /// what is open.
    ///
    /// A **stroke**, never a third fill opacity. Open is accent at 0.16 and
    /// ticked is accent at 0.10; a third value between them would be three
    /// states nobody can tell apart at a glance, which is the whole job the
    /// highlight has.
    var isFocused = false
    /// Tapping the avatar picks the row out for a bulk action. Absent where
    /// multi-select is not offered, in which case the avatar is inert.
    var onToggleSelection: (() -> Void)?
    /// Shows the row's files: the one of a name, or all for nil. Absent while a
    /// selection is open, where a chip is part of the row that is ticked.
    var onShowFiles: ((String?) -> Void)?
    /// The matched text from `SearchSnippet/get`, when this row is a search
    /// result and the server offered one. Replaces the generic preview, which
    /// in a ranked search is the same opening line on every row and says
    /// nothing about why the message came back.
    ///
    /// **Both halves, not one string.** A subject match drawn into the body
    /// slot repeats the same words twice on one row and leaves the subject
    /// line — where the eye actually looks — unmarked, so the row never says
    /// why it came back.
    var highlight: SearchHighlight?
    /// The custom labels on this conversation, resolved by the list.
    ///
    /// Passed in rather than looked up: a row that asked the store for its own
    /// labels would put a store read inside a scrolling `ForEach`, once per row
    /// per redraw, on a device that is often on battery.
    var labels: [LabelChipModel] = []
    /// The width of the **list column**, measured — not the size class.
    ///
    /// On iPad the list pane is 396–540pt, so a size-class test answers the
    /// same at both ends of that range and would therefore decide nothing. Zero
    /// until the column has been measured, which buys the narrow budget for one
    /// frame rather than briefly overflowing a column nobody has sized yet.
    var paneWidth: CGFloat = 0
    /// Whether to shout "New" on this row.
    ///
    /// **Passed in, never read from `thread.isNew`.** Drawing the row is what
    /// spends the marker: the display is reported, the column is cleared, and
    /// `@Query` republishes — so a badge bound to the column would appear and
    /// vanish inside a second while somebody was looking at it. The list holds
    /// the set in memory for as long as it is on screen instead. See
    /// ``ThreadListView``.
    var isNew = false
    /// Whether the row ends its names in a red **Draft**. Decided by the list,
    /// which knows where saying it would say nothing.
    var showsDraft = false

    /// Whether the row always names everybody. Sent and Drafts do: there the
    /// newest writer is the user, on every row alike.
    var namesEveryone = false

    /// Whom a shared mailbox's conversation is given to, by name.
    var assignee: String?

    /// Answered, where the person wants that said.
    private var isReplied: Bool { look.replied && thread.isReplied }

    private var files: (shown: [String], more: Int) { look.chips(for: thread.attachmentNames) }

    /// At accessibility sizes a row that keeps its columns has no room left
    /// for any of them: the sender truncates to "Ada Lovel…" so that a
    /// timestamp can sit beside it. Stacking is what the system's own lists
    /// do, and it is the difference between a large-text layout that works
    /// and one that merely does not crash.
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The list's own density knobs — preview lines, avatars, unread weight —
    /// all of which the server sets and none of which reached this row before.
    /// An unpopulated environment is ``ResolvedTheme/placeholder``, whose
    /// values are exactly what the row drew when they were literals.
    @Environment(\.theme) private var theme
    /// The palette is scheme-resolved at draw time, exactly like `ThemeAccent`,
    /// so the row cannot cache a light colour into a dark appearance.
    @Environment(\.colorScheme) private var colorScheme

    private var palette: ThemePalette { theme.palette(for: colorScheme) }

    /// The server's list look (pl_mail#1128), or the theme's older fields.
    @Environment(\.listLook) private var listLook
    private var look: ListLook { listLook ?? ListLook(theme: theme) }

    /// The labels as the look draws them: none when hidden.
    private var shownLabels: [LabelChipModel] { look.labels == "hidden" ? [] : labels }

    /// Grows with the text size, because the date inside it does.
    @ScaledMetric(relativeTo: .caption2) private var statusWidth: CGFloat = 44

    public init(
        thread: ListRow,
        account: AccountTag? = nil,
        isSelected: Bool = false,
        isOpen: Bool = false,
        isFocused: Bool = false,
        highlight: SearchHighlight? = nil,
        labels: [LabelChipModel] = [],
        paneWidth: CGFloat = 0,
        isNew: Bool = false,
        showsDraft: Bool = false,
        namesEveryone: Bool = false,
        assignee: String? = nil,
        onToggleStar: (() -> Void)? = nil,
        onToggleSelection: (() -> Void)? = nil,
        onShowFiles: ((String?) -> Void)? = nil
    ) {
        self.thread = thread
        self.account = account
        self.isSelected = isSelected
        self.isOpen = isOpen
        self.isFocused = isFocused
        self.highlight = highlight
        self.labels = labels
        self.paneWidth = paneWidth
        self.isNew = isNew
        self.showsDraft = showsDraft
        self.namesEveryone = namesEveryone
        self.assignee = assignee
        self.onToggleStar = onToggleStar
        self.onToggleSelection = onToggleSelection
        self.onShowFiles = onShowFiles
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 12) {
            // Dropped entirely rather than drawn blank when the theme turns
            // avatars off: a 40pt hole where the circle was is a bug, and the
            // text should take the width back.
            if look.avatars {
                avatar
                    // Optically aligned with the first line of text rather
                    // than its box: the cap height sits a little below the top
                    // of the line.
                    .padding(.top, 2)
            }

            VStack(alignment: .leading, spacing: 2) {
                topLine
                subjectLine
                snippetAndBadges
                fileChips
            }
            // The rule between rows starts where the text does, not at the
            // pane edge — an unbroken line under the avatars would draw a
            // grid, whereas one that begins at the sender reads as the rows
            // being stacked. Set here rather than at the call site so the
            // inset tracks the avatar if its size ever changes.
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }

            statusColumn
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        .background {
            if isOpen || isSelected {
                // **Square where it meets the bar.** A fill rounded on all
                // four corners left a sliver of paper between its curve and
                // the 3pt edge beside it, so the two read as two marks that
                // had missed each other rather than as one. Rounded on the
                // trailing side only: the bar *is* the leading edge.
                UnevenRoundedRectangle(
                    topLeadingRadius: 0,
                    bottomLeadingRadius: 0,
                    bottomTrailingRadius: 14,
                    topTrailingRadius: 14,
                    style: .continuous
                )
                .fill(ThemeAccent().opacity(isOpen ? 0.16 : 0.10))
            } else if thread.isUnread {
                unreadTint
            }
        }
        // The open/ticked row's own edge, drawn over the fill rather than
        // instead of it. Weight and colour are the mock's; it reads at a
        // glance down a column of rows in a way an interior fill does not,
        // and it survives the unread tint sitting under it.
        //
        // A plain rectangle, not a rounded one: its trailing side is a seam
        // with the fill, and a curve there is a gap.
        .overlay(alignment: .leading) {
            if isOpen || isSelected {
                Rectangle()
                    .fill(ThemeAccent())
                    .frame(width: 3)
                    .accessibilityHidden(true)
            }
        }
        // Over the fill, not instead of it: on a wide layout the cursor and
        // the open message are the same row, and a stroke that replaced the
        // fill would make moving the keyboard look like closing the message.
        //
        // Still a **stroke**, deliberately, now that unread has a fill of its
        // own: three fills on one row is exactly the confusion the original
        // rule was written against, and the keyboard cursor is the one of the
        // three that has to stay legible on top of either of the others.
        //
        // Drawn only where it says something the row does not already say. On a
        // wide layout moving the cursor moves the selection, so the cursor and
        // the open message are the same row and the stroke merely outlines a row
        // that is already marked — which on a real device read as a heavy box
        // around whatever had just been tapped. Collapsed, where a cursor can
        // sit on a row without opening it, it is the only thing marking that row
        // and it stays.
        .overlay {
            if isFocused, isOpen == false, isSelected == false {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(ThemeAccent(), lineWidth: 2)
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityDescription)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: Text(thread.isFlagged ? .ui("Unstar") : .ui("Star"))) {
            onToggleStar?()
        }
        .accessibilityAction(named: Text(isSelected ? .ui("Deselect") : .ui("Select"))) {
            onToggleSelection?()
        }
        .accessibilityActions {
            if thread.hasAttachment, let onShowFiles {
                Button(.ui("Show attachments")) { onShowFiles(nil) }
            }
        }
    }

    /// The unread row's own paper, one step lighter than the pane's.
    ///
    /// **A fill, which this row used to refuse.** Weight alone carried unread
    /// before; the redesign's list is scanned in blocks rather than row by
    /// row, and a tint is what makes "how much of this screen is unread"
    /// answerable without reading any of it. The mock draws white at 40% over
    /// the surface, which is what ``ThemePalette/unreadTint`` carries — derived
    /// per theme, so dark mode lifts by its own much smaller step instead of
    /// washing out.
    ///
    /// Read from the palette rather than stated as `white.opacity(0.4)` for
    /// that reason: the literal is a light-mode value and dark mode is undrawn
    /// (spec Q7).
    private var unreadTint: some View {
        UnevenRoundedRectangle(
            topLeadingRadius: 0,
            bottomLeadingRadius: 0,
            bottomTrailingRadius: 14,
            topTrailingRadius: 14,
            style: .continuous
        )
        .fill(palette.unreadTint.color)
    }

    /// Which account a row arrived in, as an 8pt dot at the head of its top
    /// line.
    ///
    /// **Was a 10pt triangle in the row's bottom leading corner, and that did
    /// not survive a real device.** Hard against the row's leading edge it
    /// clipped into the separator and the open row's 3pt accent border, and at
    /// that size a wedge with two straight edges reads as a rendering artifact
    /// rather than as information — which is worse than no marker at all,
    /// because a glitch is something a reader tries to make sense of.
    ///
    /// A dot instead, and deliberately the *same* dot the sidebar puts beside
    /// an account address: one idiom for "this is which account", so the
    /// colour in the list is legible by looking at the sidebar rather than by
    /// being told. It sits at the start of the top line — where the eye already
    /// begins — inside the text block, so it clips against nothing.
    ///
    /// It still replaces the dot-and-name chip that used to cost every row of a
    /// unified feed a word of width; the account is named in the row's
    /// accessibility sentence, which is where the name was doing real work.
    ///
    /// Seeded on the account key, exactly as the chip was, so renaming a
    /// mailbox does not recolour its mail.
    /// **Not drawn on the row.** The design carries account colour in the
    /// sidebar's Accounts legend, and a mark every single row wears is a mark
    /// that distinguishes nothing while costing the sender's line its opening.
    /// Kept because the legend it pairs with is what makes it readable, and
    /// because the row's spoken sentence still names the account.
    @ViewBuilder
    private var accountDot: some View {
        if let account {
            Circle()
                .fill(AvatarPalette.color(for: account.key))
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var avatar: some View {
        let circle = SenderAvatar(
            name: thread.latestSender,
            address: thread.participantsAddress,
            isSelected: isSelected,
            picture: thread.senderPicture
        )

        if let onToggleSelection {
            Button(action: onToggleSelection) { circle }
                .buttonStyle(.plain)
                // The circle is 40pt; the tap target has to clear 44.
                .frame(width: 44, height: 44)
                .contentShape(.rect)
                .accessibilityHidden(true)
        } else {
            circle
        }
    }

    @ViewBuilder
    private var topLine: some View {
        if dynamicTypeSize.isAccessibilitySize {
            // Date on its own line, sender free to wrap. Two lines of a name
            // people can read beats one line of a name they cannot.
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    senderName.lineLimit(2)
                    messageCountBadge
                    draftMark
                }

                // Below the name at accessibility sizes rather than beside it.
                // A capsule sharing the line with a two-line wrapped name at
                // 53pt text leaves the name about four characters, which is
                // the truncation this row's whole layout exists to avoid.
                statusPill
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                // Ahead of the sender, where the mock puts it: it is the one
                // thing on the row that is worth seeing before knowing who
                // sent it, and a pill at the very start of the line is found
                // by running the eye down a single edge.
                statusPill
                senderName.lineLimit(1)
                messageCountBadge
                draftMark

                Spacer(minLength: 4)
            }
        }
    }

    /// "New" — never displayed to this user before, and arrived in the last
    /// day.
    ///
    /// On the top line, where the eye starts, because that is the whole claim
    /// it makes: this is mail you have not seen on any device. It is
    /// deliberately not the unread dot in the trailing column — new and unread
    /// are different facts and are allowed to disagree, and a conversation read
    /// on a laptop this morning is still new to a phone that has never drawn
    /// its row.
    ///
    /// Accent-tinted rather than red: it is a fact about the row, not a warning
    /// about it, and red beside the amber star and the green unread dot would
    /// make three saturated colours competing on one row.
    ///
    /// Filled rather than tinted since the redesign.
    @ViewBuilder
    private var statusPill: some View {
        if isNew {
            pill(Text(.ui("New")), fill: ThemeAccent(), ink: palette.accentInk.color)
        }
    }

    /// 10pt bold uppercase on a filled capsule, per the mock. The ink is
    /// passed in rather than assumed white: the accent is user-set, and a pale
    /// one wants black on it — which is exactly what ``ThemePalette/accentInk``
    /// is derived to answer.
    private func pill(_ text: Text, fill: some ShapeStyle, ink: Color) -> some View {
        text
            .font(.system(size: 10, weight: .bold))
            .textCase(.uppercase)
            .foregroundStyle(ink)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(fill, in: Capsule())
            .fixedSize()
    }

    private var senderName: some View {
        Text(participants)
            .font(.subheadline)
            .fontWeight(look.unreadEmphasis.weight(isUnread: thread.isUnread))
            // The read row's sender steps down the ink ladder rather than to
            // `.secondary`, which is a system grey and reads cold against
            // paper. Unread keeps full ink: the weight and the colour say the
            // same thing, which is what makes the state readable at a glance
            // for anyone the weight alone does not reach.
            .foregroundStyle(thread.isUnread ? palette.ink.color : palette.inkMuted.color)
    }

    /// Outside the truncated names, so a long list of people cuts the names
    /// short and never this: without it, the snippet of an unsent reply reads
    /// like one that has gone.
    @ViewBuilder
    private var draftMark: some View {
        if showsDraft {
            Text(.ui("Draft"))
                .font(.subheadline)
                .foregroundStyle(palette.danger.color)
                .fixedSize()
        }
    }

    /// Bare, not a pill. A capsule around two digits is a badge, and a badge
    /// claims the reply count is worth acting on; it is only ever context for
    /// the sender beside it. Small and muted says that.
    @ViewBuilder
    private var messageCountBadge: some View {
        if look.messageCount, thread.messageCount > 1 {
            Text("\(thread.messageCount)")
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(.tertiary)
        }
    }

    /// The subject, with the search's own marked-up version preferred.
    ///
    /// Drawn here rather than in the preview slot below: the server marks the
    /// subject when the subject is what matched, and putting that string under
    /// the subject line shows the same words twice while leaving the line the
    /// eye actually reads unmarked.
    private var subjectLine: some View {
        (repliedMark + Text(subjectText) + inlinePreview)
            .font(.subheadline)
            .fontWeight(look.unreadEmphasis.weight(isUnread: thread.isUnread))
            // One rung apart from the sender's pair, so the two lines of a
            // read row are still ordered by importance instead of flattening
            // into one grey block.
            .foregroundStyle(thread.isUnread ? palette.ink.color : palette.inkSoft.color)
            // The subject is the one line worth reading in full. At large
            // sizes it gets a second line rather than an ellipsis. The star
            // no longer shares this line, so wrapping costs nothing.
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The preview after the subject, on its line, when the look says inline.
    /// Part of the subject's own text, so it wraps and truncates with it.
    private var repliedMark: Text {
        guard isReplied else { return Text(verbatim: "") }
        return Text("\(Image(systemName: "arrowshape.turn.up.left"))\u{2009} ")
            .font(.caption2)
            .fontWeight(.regular)
            .foregroundColor(palette.inkFaint.color)
    }

    /// The files by name, on a line of their own, for the look that asks.
    @ViewBuilder
    private var fileChips: some View {
        let files = files

        if files.shown.isEmpty == false {
            HStack(spacing: 4) {
                ForEach(Array(files.shown.enumerated()), id: \.offset) { _, name in
                    chipButton(showing: name) { fileChip(name) }
                }
                if files.more > 0 {
                    chipButton(showing: nil) {
                        Text(.ui("+\(files.more)"))
                            .font(.caption)
                            .foregroundStyle(palette.inkSoft.color)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().strokeBorder(palette.line.color))
                            .fixedSize()
                    }
                }
            }
            .padding(.top, 3)
            .accessibilityHidden(true)
        }
    }

    /// Hidden from VoiceOver with the chips: a row is one element there, and
    /// "Show attachments" is its action.
    @ViewBuilder
    private func chipButton(
        showing name: String?, @ViewBuilder chip: () -> some View
    ) -> some View {
        if let onShowFiles {
            Button {
                onShowFiles(name)
            } label: {
                chip().contentShape(.capsule)
            }
            .buttonStyle(.plain)
        } else {
            chip()
        }
    }

    private func fileChip(_ name: String) -> some View {
        // Not a `Label`, which in a list keeps a column free for its icon.
        HStack(spacing: 4) {
            Image(systemName: "paperclip")
                .imageScale(.small)
            // The middle goes, so the ending still says what kind of file.
            Text(verbatim: name)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .font(.caption)
        .foregroundStyle(palette.inkSoft.color)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Capsule().strokeBorder(palette.line.color))
    }

    private var inlinePreview: Text {
        guard look.previewInline, thread.snippet.isEmpty == false else { return Text(verbatim: "") }
        return Text(verbatim: "  " + thread.snippet)
            .font(.footnote)
            .fontWeight(.regular)
            .foregroundColor(palette.inkFaint.color)
    }

    /// When it arrived, and what state it is in — one narrow strip down the
    /// trailing edge.
    ///
    /// A floor on the width rather than a fixed one, so the dates line up with
    /// each other instead of ragging between "09:41" and "12 Mar", and a
    /// starred row is exactly as wide as an unstarred one — while a date that
    /// genuinely needs more room, at an accessibility text size, takes it from
    /// the subject rather than spilling over it.
    private var statusColumn: some View {
        VStack(alignment: .trailing, spacing: 5) {
            Text(relativeDate)
                .font(.caption2)
                .foregroundStyle(palette.inkFaint.color)
                .lineLimit(1)
                .fixedSize()

            if thread.hasAttachment, look.attachments != "hidden", files.shown.isEmpty {
                Image(systemName: "paperclip")
                    .font(.caption2)
                    .foregroundStyle(palette.inkFaint.color)
            }

            if thread.isEncrypted {
                Image(systemName: "lock.fill")
                    .font(.caption2)
                    .foregroundStyle(palette.inkFaint.color)
                    .accessibilityLabel(Text(.ui("End-to-end encrypted")))
            }

            if thread.isPinned {
                Image(systemName: "pin.fill")
                    .font(.caption2)
                    .foregroundStyle(palette.accent.color)
                    .accessibilityLabel(Text(.ui("Pinned")))
            }

            if showsStar { star }

            // Green rather than the tint, so unread is legible as unread and
            // not confused with the accent-coloured highlight the open row
            // already carries. The green is the palette's `success`, which is
            // the same green the mock uses for this dot — and, unlike
            // `Color.green`, it is held to the contrast floor on every theme.
            if thread.isUnread {
                Circle()
                    .fill(palette.success.color)
                    .frame(width: 8, height: 8)
            }
        }
        .frame(minWidth: statusWidth, alignment: .trailing)
        .accessibilityHidden(true)
    }

    /// A control when the list can act on it, a plain indicator when it
    /// cannot — never a button that looks tappable and does nothing.
    ///
    /// The unstarred glyph stays drawn, faintly, rather than appearing only
    /// once starred. A star that is invisible until it is on cannot be turned
    /// on, and starring is the one row action worth reaching without a swipe
    /// or a long press.
    @ViewBuilder
    private var star: some View {
        if let onToggleStar {
            Button(action: onToggleStar) {
                starIcon
            }
            .buttonStyle(.plain)
            // The glyph is well under the 44pt minimum on its own. A
            // *minimum* rather than a size: at an accessibility text size
            // the glyph outgrows any fixed box and would draw over the
            // unread dot stacked beneath it.
            .frame(minWidth: 30, minHeight: 22)
            .contentShape(.rect)
            .accessibilityHidden(true)
        } else if thread.isFlagged {
            starIcon
        }
    }

    /// Whether the star is drawn: always, or only once set when the look
    /// says "hover" — a touch screen has no hover, so a set star is all of it.
    private var showsStar: Bool { look.star != "hover" || thread.isFlagged }

    /// Amber rather than the system orange, which next to muted avatars is the
    /// most saturated thing on screen and pulls the eye off the subject.
    ///
    /// From ``ThemePalette/star`` rather than stated here: the amber is a
    /// token now, held to the 3:1 glyph floor on every theme, and it is
    /// deliberately not ``ThemePalette/warning`` — a mark the user put there
    /// themselves must not wear the colour that means something is wrong.
    private var starIcon: some View {
        Image(systemName: thread.isFlagged ? "star.fill" : "star")
            .font(.caption2)
            .foregroundStyle(
                thread.isFlagged ? palette.star.color : palette.inkFaint.color.opacity(0.45)
            )
            .contentTransition(.symbolEffect(.replace))
    }

    /// The subject as it should be drawn, marked up when the search says the
    /// subject matched. Separate from ``subject`` so the plain string stays
    /// available for the accessibility sentence, which must not carry the
    /// server's markup.
    private var subjectText: AttributedString {
        guard let marked = highlight?.subject else { return AttributedString(subject) }

        return highlighted(marked, in: .subheadline)
    }

    /// The third and last line: what the user labelled it, then what it says.
    ///
    /// **One line, not two.** The design puts the label chip in front of the
    /// preview rather than under it, and the difference is a quarter of the
    /// row's height on every row in the list — a mailbox that shows twelve
    /// conversations instead of nine on the same screen. The chips keep the
    /// leading edge because a label is the one thing on this line the reader
    /// put there themselves; the preview takes whatever is left and truncates,
    /// which is what a preview is for.
    @ViewBuilder
    private var snippetAndBadges: some View {
        if hasBadges || look.previewLines > 0 {
            HStack(alignment: .center, spacing: 6) {
                badges
                snippetLine
            }
        }
    }

    private var hasBadges: Bool {
        thread.snoozedUntil != nil || shownLabels.isEmpty == false || assignee != nil
    }

    /// The preview, at whatever depth the theme asks for.
    ///
    /// **Zero lines means no view at all, not a `lineLimit(0)`.** SwiftUI reads
    /// zero as "no limit", so the naive spelling of "turn the preview off"
    /// gives an unlimited preview — a five-paragraph message drawn in full in
    /// a list row.
    @ViewBuilder
    private var snippetLine: some View {
        if look.previewLines > 0 {
            // Only the body half reaches this slot. A subject match belongs on
            // the subject line, and a row with neither falls back to its own
            // stored preview, which is honest rather than blank.
            if let snippet = highlight?.body {
                Text(highlighted(snippet, in: .footnote))
                    .font(.footnote)
                    .foregroundStyle(palette.inkFaint.color)
                    .lineLimit(look.previewLines)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if thread.snippet.isEmpty == false {
                Text(thread.snippet)
                    .font(.footnote)
                    .foregroundStyle(palette.inkFaint.color)
                    .lineLimit(look.previewLines)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// The server's snippet as attributed text.
    ///
    /// Built through `SnippetText`, which understands the one tag the server
    /// emits and leaves everything else as the characters the sender typed —
    /// this string is message content, and the whole point is that it cannot
    /// carry markup of its own.
    ///
    /// `font` is the line's own font, so a marked run can be made heavier
    /// without also being resized: passing the wrong one shows as a subject
    /// whose matched words are footnote-sized.
    private func highlighted(_ html: String, in font: Font) -> AttributedString {
        var result = AttributedString()

        for run in SnippetText.runs(from: html) {
            var piece = AttributedString(run.text)

            if run.isHighlighted {
                piece.foregroundColor = .primary
                piece.font = font.weight(.semibold)
            }

            result.append(piece)
        }

        return result
    }

    /// The row's quiet metadata. Kept on its own line so a long subject never
    /// competes with it for width, and omitted entirely when there is none —
    /// an empty line would make every row taller for the sake of a few.
    ///
    /// The account no longer appears here — it is the dot at the head of the
    /// top line now; see ``accountDot``.
    @ViewBuilder
    private var badges: some View {
        if hasBadges {
            HStack(spacing: 8) {
                // With a person in front of it, so it cannot be taken for a
                // label. Capped: a long name would push the labels out.
                if let assignee {
                    HStack(spacing: 3) {
                        Image(systemName: "person")
                        Text(verbatim: assignee)
                            .lineLimit(1)
                            .frame(maxWidth: 110)
                    }
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted.color)
                }

                // Before the rest of the line, because a label is the one thing here the
                // user put there themselves. The cluster draws nothing at all
                // when there are no labels, so it costs a row without them
                // neither height nor spacing.
                if look.labels == "dots" {
                    labelDots
                } else {
                    LabelChipCluster(shownLabels, paneWidth: paneWidth)
                }

                if let snoozedUntil = thread.snoozedUntil {
                    // Tinted rather than grey: a snoozed conversation is not
                    // in the inbox, and a row that looks identical to its
                    // neighbours would be a surprise when it reappears.
                    Label(SnoozeMenu.badge(for: snoozedUntil), systemImage: "clock")
                        .font(.caption2)
                        .foregroundStyle(.themeAccent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(ThemeAccent().opacity(0.12), in: Capsule())
                }
            }
            // Never squeezed by the preview beside it: a chip clipped to three
            // characters says less than no chip, and the preview is the thing
            // on this line that is allowed to end in an ellipsis.
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityHidden(true)
        }
    }

    /// A label as its colour alone, for the "dots" look.
    private var labelDots: some View {
        HStack(spacing: 3) {
            ForEach(Array(shownLabels.prefix(6).enumerated()), id: \.offset) { _, label in
                Circle()
                    .fill(LabelTint.color(for: label.color, seed: label.seed))
                    .frame(width: 7, height: 7)
            }
        }
    }

    // MARK: - Presentation

    private var participants: String {
        let names =
            look.sender == "latest" && namesEveryone == false
            ? thread.latestSender : thread.participantsSummary

        return names.isEmpty ? "(unknown sender)" : names
    }

    /// The web UI falls back to a translated "(no subject)" rather than
    /// showing an empty row; a blank line reads as a rendering bug.
    private var subject: String {
        // The server sees "..." where the sender protected the subject; what
        // it really says opens only in the reader.
        if thread.isEncrypted, thread.subject == "..." || thread.subject?.isEmpty != false {
            return String(localized: .ui("Encrypted message"))
        }
        guard let subject = thread.subject, subject.isEmpty == false else {
            return "(no subject)"
        }

        return subject
    }

    private var relativeDate: String {
        let date = thread.latestReceivedAt

        if look.date == "full" {
            return date.onClock(date: .numeric, time: .shortened)
        }

        if Calendar.current.isDateInToday(date) {
            return date.onClock(date: .omitted, time: .shortened)
        }

        if Calendar.current.isDate(date, equalTo: .now, toGranularity: .year) {
            return date.formatted(.dateTime.day().month(.abbreviated))
        }

        return date.formatted(.dateTime.year().month(.abbreviated))
    }

    /// The visual affordances are colour, weight and icons, none of which
    /// VoiceOver can read, so the state is spelled out here instead.
    private var accessibilityDescription: String {
        var parts: [String] = []

        if isSelected { parts.append("Selected") }
        // Before "Unread", and said even when the row is also unread: the
        // capsule is the first thing a sighted reader sees, and the two are
        // different claims rather than one restated.
        if isNew { parts.append("New") }
        if isReplied { parts.append(String(localized: .ui("Replied"))) }
        if thread.isPinned { parts.append("Pinned") }
        if thread.isUnread { parts.append("Unread") }
        if thread.isFlagged { parts.append("Starred") }

        if showsDraft { parts.append(String(localized: .ui("Holds a draft"))) }

        parts.append("From \(participants)")
        parts.append(subject)

        // Spoken in full, and every one of them — the badge row is
        // `.accessibilityHidden`, and the cluster on screen shows at most two
        // chips plus a count. Colour alone carries nothing here, and "+2" read
        // aloud names nothing at all.
        //
        // The spoken path rather than the leaf, so two labels called `Q1` under
        // different parents are told apart by ear as well as by eye.
        for label in labels { parts.append(label.path) }

        if let assignee { parts.append(String(localized: .ui("Assigned to \(assignee)"))) }
        if thread.messageCount > 1 { parts.append("\(thread.messageCount) messages") }
        if thread.hasAttachment { parts.append("Has attachment") }
        if let snoozedUntil = thread.snoozedUntil {
            parts.append(
                "Snoozed until "
                    + snoozedUntil.onClock(date: .abbreviated, time: .shortened))
        }
        if let account { parts.append(account.name) }

        parts.append(thread.latestReceivedAt.onClock(date: .abbreviated, time: .shortened))

        return parts.joined(separator: ", ")
    }
}

#endif

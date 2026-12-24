#if os(iOS)

public import PLMailCore

import JMAPKit
import QuickLook
import SwiftUI

/// One conversation.
///
/// Newest expanded, older collapsed to header rows — the shape the web UI
/// uses, and the one that makes a long thread readable without scrolling
/// past everything already read.
public struct ThreadReaderView: View {
    @State private var loader: ThreadLoader
    @State private var expanded: Set<String> = []
    /// The pending mark-read, while the web's delay runs (pl_mail#1119).
    @State private var markReadTimer: Task<Void, Never>?
    /// Folds the reader opened, by their first message's id (pl_mail_ios#11).
    @State private var openedFolds: Set<String> = []

    /// Conversation order (pl_mail#976): the app's own setting, since the
    /// web's `reading.newest_first` is not on the wire.
    @AppStorage(ConversationOrder.storageKey) private var newestFirst = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The chips' tints and the reader's own animation curves, both of which
    /// the server sets and neither of which reached this view before.
    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.standardAnimation) private var standardAnimation
    @Environment(\.slowAnimation) private var slowAnimation
    /// Whether there is a pane card behind this view, which is what decides
    /// who lays the paper down — see the `background` below. Read from the
    /// environment for the same reason ``ThreadListView`` does: the reader is
    /// also built by a standalone window, which has no shell to ask.
    @Environment(\.mailLayout) private var layout
    @Environment(\.displayScale) private var displayScale
    /// Read only to hand on to the composer sheet below — see there.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Whether the reply bar drops its words.
    ///
    /// At accessibility sizes "Reply" and "Forward" do not fit their capsules
    /// and hyphenate — "Re-ply", "For-ward", stacked over two lines inside a
    /// pill. The icons are the ones Mail uses and are already labelled for
    /// VoiceOver, which is what someone at these sizes is most likely using.
    private var compactActions: Bool { dynamicTypeSize.isAccessibilitySize }
    /// Persisted rather than view state: this is a decision the user made,
    /// and as `@State` it did not survive walking back to the list.
    private let remoteContent = RemoteContentPolicy()
    /// Bumped when a sender is trusted, purely to re-render the messages that
    /// were showing a blocked notice.
    @State private var remoteContentRevision = 0
    @State private var blockedRemoteContent: Set<String> = []
    @State private var previewedAttachment: URL?
    /// The message whose raw source is on screen, if any.
    ///
    /// Held as the snapshot rather than an id so the sheet keeps rendering the
    /// message it was opened for even if a sync reorders the thread underneath
    /// it — a source view that silently swaps to a different message is worse
    /// than a stale one.
    @State private var sourceMessage: MessageSnapshot?
    /// Which messages the scroll view currently reports as on screen.
    ///
    /// Half of the "has this actually been read?" answer; ``expanded`` is the
    /// other half. Kept here rather than inside ``MessageView`` because a card
    /// cannot see its own position in the scroll view it is drawn in.
    @State private var visibleMessages: Set<String> = []
    /// Decides which messages are owed a mark-read write, and remembers which
    /// have already had one so scrolling does not re-issue them.
    @State private var receipts = ReadReceipts()
    @State private var composing: ComposeModel.Kind?
    @State private var isPickingLabels = false
    @State private var isUnlocking = false
    @State private var isPickingSnoozeDate = false
    @State private var discardFailed = false
    @State private var assignFailed = false
    /// Which of a shared mailbox's people wrote what, by email id.
    @State private var writers: [String: EmailWriters] = [:]
    @State private var assistant: ReaderAssistant
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(ServerPreferences.replyAllFirstKey) private var replyAllFirst = false
    @State private var find = ThreadFindModel()
    @State private var isFinding = false
    @Environment(\.dismiss) private var dismiss
    /// P6's scenes. Nil-checked rather than assumed: `supportsMultipleWindows`
    /// is false on iPhone and on an iPad with multitasking switched off, and an
    /// "Open in new window" that opens nothing is worse than its absence.
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows

    private let subject: String
    private let blobs: BlobCache
    private let downloadContext: DownloadContext
    private let accountKey: String
    private let accountID: AccountID
    private let client: JMAPClient
    private let store: SyncStore
    /// The label picker, which needs this account's labels, and one flag.
    ///
    /// The flag is `isDeviceOffline`, which the attachment grid needs to
    /// decide whether to offer a control that would spend bytes. Read here and
    /// handed down as a `Bool` rather than passing the service into a message
    /// card: a card that could reach the sync engine is a card that will
    /// eventually write through it.
    private let sync: MailSyncService
    private let actions: MailActions
    private let outbox: OutboxSender
    private let threadID: String
    /// Asks the shell for what comes after this conversation. Nil in a window
    /// of its own, where nothing does.
    private let onLeave: (() -> Void)?
    /// The one email a row stood for when the lists show single emails
    /// (pl_mail#615): shown alone until the user opens the whole
    /// conversation, and what the reader's actions act on.
    @State private var focusedEmailID: String?

    public init(
        threadID: String,
        focusedEmailID: String? = nil,
        accountKey: String,
        accountID: AccountID,
        subject: String,
        client: JMAPClient,
        store: SyncStore,
        sync: MailSyncService,
        blobs: BlobCache,
        actions: MailActions,
        outbox: OutboxSender,
        credential: Credential,
        onLeave: (() -> Void)? = nil
    ) {
        self.onLeave = onLeave
        self.subject = subject
        self.blobs = blobs
        self.accountKey = accountKey
        self.accountID = accountID
        self.client = client
        self.store = store
        self.sync = sync
        self.actions = actions
        self.outbox = outbox
        self.threadID = threadID
        _focusedEmailID = State(initialValue: focusedEmailID)
        downloadContext = DownloadContext(
            accountID: accountID, client: client, credential: credential)
        _assistant = State(
            wrappedValue: ReaderAssistant(
                assistant: Assistant(client: client), threadID: threadID, accountID: accountID,
                language: MessageTranslation.appLanguage))
        _loader = State(
            wrappedValue: ThreadLoader(
                threadID: threadID,
                accountKey: accountKey,
                accountID: accountID,
                client: client,
                store: store,
                encryption: sync.encryption
            )
        )
    }

    public var body: some View {
        ScrollViewReader { scroller in
            reader(scroller)
                // Navigating the find moves the thread to the match. Driven
                // from here rather than from the bar, because the scroll view
                // this has to move is the one wrapped above.
                .onChange(of: find.current) { _, match in
                    guard let match else { return }
                    reveal(match, with: scroller)
                }
        }
        // Out here rather than among the reader's other modifiers: that chain
        // is as long as the compiler will type-check.
        .alert(.ui("The draft couldn't be deleted"), isPresented: $discardFailed) {
            Button(.ui("OK"), role: .cancel) {}
        }
        .alert(.ui("The conversation could not be assigned."), isPresented: $assignFailed) {
            Button(.ui("OK"), role: .cancel) {}
        }
        // Only while it is in front: a conversation left open in a pocket is
        // being read by nobody.
        .task(id: BeingHere(threadID: threadID, isActive: scenePhase != .background)) {
            guard scenePhase != .background else { return }
            await sync.team.hold(accountKey: accountKey, threadID: threadID, as: .reading)
        }
        .task(id: loader.messages.map(\.emailID)) {
            let found = await sync.team.writers(
                of: loader.messages.map(\.emailID), accountKey: accountKey)
            // Nothing found is as often "not reachable" as "nobody": what is
            // already said stays.
            if found.isEmpty == false { writers = found }
        }
        // Again with every message that comes or goes: a summary the server
        // has kept says whether the conversation has moved on since.
        .task(id: summarisable) {
            guard summarisable > 0 else { return }
            await assistant.open(messages: summarisable)
        }
        .onDisappear { assistant.leave() }
    }

    /// The server summarises messages, and an unfinished reply is not one.
    private var summarisable: Int {
        loader.messages.count { $0.isDraft == false }
    }

    @ViewBuilder
    private var summary: some View {
        if assistant.offersSummary(ofMessages: summarisable) {
            ConversationSummaryView(
                summary: assistant.summary, isReadingAll: assistant.isReadingAll,
                onSummarise: { assistant.summarise(all: $0) },
                onStop: { assistant.stopSummary() }
            )
            .padding(.top, 10)
        }
    }

    /// Not for the user's own drafts, and not for encrypted mail, whose words
    /// the server does not hand to a model.
    private func translation(of message: MessageSnapshot) -> MessageTranslation? {
        guard assistant.capability?.translation != nil, message.isDraft == false,
            message.isEncrypted == false, message.encryption == nil, message.isOpenedHere == false
        else { return nil }

        let id = message.emailID
        return MessageTranslation(
            answer: assistant.translation(of: id), isShown: assistant.isTranslated(id),
            target: MessageTranslation.name(of: assistant.targetLanguage),
            onOriginal: { assistant.showOriginal(id) },
            onTranslate: { assistant.translate(id) })
    }

    private var account: AccountSnapshot? {
        sync.accounts.first { $0.accountKey == accountKey }
    }

    private var assignment: ConversationAssignment? {
        guard let account else { return nil }
        return ConversationAssignment(
            account: account,
            assigneeID: sync.team.assigneeID(
                accountKey: accountKey, threadID: threadID, stored: loader.assigneeID))
    }

    /// Whose the conversation is and who else has it open, in a shared mailbox.
    @ViewBuilder
    private var teamLines: some View {
        let others = sync.team.others(accountKey: accountKey, threadID: threadID)

        if let assignment {
            AssigneeMenu(assignment: assignment) { personID in
                Task {
                    let isTaken = await sync.team.assign(
                        threadID, to: personID, accountKey: accountKey)
                    if isTaken == false { assignFailed = true }
                }
            }
            .padding(.top, 8)
        }
        if others.isEmpty == false {
            PresenceLines(others: others)
                .padding(.top, 8)
        }
    }

    private func reader(_ scroller: ScrollViewProxy) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                header

                let items = foldItems
                ForEach(Array(items.enumerated()), id: \.element) { offset, item in
                    // B2: no rule touches the fold card, above or below; its
                    // own fill sets it apart.
                    if Self.isFold(item) == false,
                        offset == 0 || Self.isFold(items[offset - 1]) == false
                    {
                        separator
                    }
                    switch item {
                    case .message(let index):
                        row(for: loader.messages[index], with: scroller)
                    case .fold(let indices):
                        foldCard(indices.map { loader.messages[$0] })
                    }
                }

                if focusIndex != nil, loader.messages.count > 1 {
                    separator
                    Button {
                        focusedEmailID = nil
                    } label: {
                        Label(
                            .ui("Show the whole conversation (\(loader.messages.count))"),
                            systemImage: "text.bubble")
                    }
                    .padding(16)
                }
            }
            // Full bleed, because the hairlines are: a rule that stops short of
            // the measure reads as a box someone forgot to close. The messages
            // keep their own 16pt text inset.
            .padding(.bottom, 12)

            // A line of text is readable up to roughly 75 characters and
            // painful past it. On a 13" iPad the detail column is wide enough
            // to run to twice that, so the measure is capped and centred
            // rather than filled. The cap is wider than any iPhone, so the
            // phone layout is untouched.
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
        // The thread is flat now: one surface with rules across it rather than
        // a stack of cards on the window. So the scroll view must not paint
        // anything of its own — the pane card behind it is the paper.
        .scrollContentBackground(.hidden)
        // Collapsed there is no pane behind, so the reader lays the paper down
        // itself; separated it must not, or it would paint over the pane card
        // and square off its rounded corners. The same split, and the same
        // reasoning, as `ThreadListView`.
        .background(layout.isSeparated ? Color.clear : palette.surface.color)
        // iOS 26 paints a "hard" edge effect behind a bar over scrolling
        // content, which over a pane card lands as an opaque square band across
        // the card's top. The list already asks for the soft one; the reader
        // needs it too on the layouts that still have a bar.
        .scrollEdgeEffectStyle(.soft, for: .top)
        // Empty on purpose: the subject is the headline at the top of the
        // content, at the size a subject deserves. Repeating it in the bar,
        // truncated to a column's width, says the same thing twice and worse.
        .navigationTitle(.ui(""))
        .navigationBarTitleDisplayMode(.inline)
        // **Hidden on a separated layout**, exactly as the list's is, and for
        // the same two reasons. A navigation bar is laid out in the *column's*
        // full bounds rather than inside the pane's margins, so its buttons
        // hugged the screen's trailing edge past the card and made the reader
        // read as a different surface from the carded list beside it; and the
        // thread scrolled underneath them, which is how a subject ended up
        // half-behind Archive. The same actions are drawn by ``actionBar``, at
        // the top of the card, with the thread starting below it. Collapsed the
        // bar stays: it carries the back button to the list.
        .toolbarVisibility(layout.isSeparated ? .hidden : .automatic, for: .navigationBar)
        .toolbar {
            // Never both: the two draw the same actions and carry the same
            // keyboard shortcuts, and a duplicated `.keyboardShortcut` is a
            // shortcut with two claimants.
            if layout.isSeparated == false { toolbar }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if layout.isSeparated { actionBar }
        }
        .safeAreaInset(edge: .top) {
            if isFinding {
                ThreadFindBar(model: find, onClose: closeFind)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        // Read again on the way out: a draft edited or sent from here is
        // otherwise still drawn as it was before.
        .sheet(item: $composing, onDismiss: { Task { await loader.load() } }) { kind in
            ComposeView(
                kind: kind, accountKey: accountKey, accountID: accountID,
                client: client, store: store, outbox: outbox, team: sync.team
            )
            // **Injected explicitly**, for the reason spelled out where the
            // shell presents the same sheet: a sheet is its own hosting
            // context and does not reliably inherit the environment set below
            // it in the chain. Without this the composer opened from a
            // conversation drew the default palette while the thread behind it
            // was themed. The reduce-motion flag is read here rather than
            // resolved because this is the presenting view — the same
            // arrangement `MailView` uses, and the only place the rule about
            // never consulting it in a view does not apply.
            .environment(\.theme, theme)
            .resolvedMotion(theme.motion, reduced: reduceMotion)
        }
        .safeAreaInset(edge: .bottom) { replyBar }
        .undoOverlay(actions)
        .overlay { statusOverlay }
        .quickLookPreview($previewedAttachment)
        .sheet(isPresented: $isPickingSnoozeDate) {
            SnoozeDatePicker { until in
                Task { await actions.snooze(target, until: until) }
                leave()
            }
        }
        .sheet(isPresented: $isUnlocking) {
            UnlockKeysView(encryption: sync.encryption) {
                Task { await loader.reopen() }
            }
        }
        .sheet(isPresented: $isPickingLabels) {
            LabelPickerView(target: target, sync: sync, actions: actions, store: store)
        }
        // Whatever the loader publishes is what gets searched, so a reply that
        // lands mid-search is searched too rather than being the one message
        // the count does not know about.
        .onChange(of: loader.messages) { _, messages in
            find.update(messages: messages)
            markDisplayedAsRead()
        }
        // Expanding a message that is already on screen is a read the instant
        // it happens; without this the write waits for the next scroll, and on
        // a short thread there may never be one.
        .onChange(of: expanded) { _, _ in markDisplayedAsRead() }
        // Leaving before the delay ran out is not having read it.
        .onDisappear { markReadTimer?.cancel() }
        .sheet(item: $sourceMessage) { message in
            MessageSourceSheet(
                message: message, blobs: blobs, downloadContext: downloadContext)
        }
        .task {
            await loader.load()
            expandNewest()
        }
        .task {
            await sync.trustedSenders.refresh(atMostEvery: .seconds(60))
            remoteContentRevision += 1
        }
        // Published for the scene rather than for this view's focus: the menu
        // bar has to be live while the caret is in the find bar or nowhere at
        // all. See ``MailMessageCommands``.
        .focusedSceneValue(\.mailMessageCommands, messageCommands)
        // Handoff, and nothing else — see ``describeActivity(_:)``. Active only
        // once there is a conversation to hand off; an activity advertised over
        // an empty reader offers the other device a blank screen.
        .userActivity(
            Self.readingActivityType,
            isActive: loader.messages.isEmpty == false,
            describeActivity)
    }

    /// Marks read exactly the messages that are expanded *and* on screen.
    ///
    /// Replaces a single whole-thread write on appear. That version cleared the
    /// unread state of every message in the conversation the moment it opened,
    /// so reading the newest reply of a forty-message thread marked
    /// thirty-nine unseen messages read everywhere the account is signed in.
    private func markDisplayedAsRead() {
        // The person's choice on the web: at once, after some seconds of
        // reading what is on screen, or never.
        guard let delay = ServerPreferences.markReadDelay() else { return }
        markReadTimer?.cancel()
        guard delay > 0 else {
            claimDisplayed()
            return
        }
        markReadTimer = Task {
            try? await Task.sleep(for: .seconds(delay))
            guard Task.isCancelled == false else { return }
            claimDisplayed()
        }
    }

    private func claimDisplayed() {
        let claimed = receipts.claim(
            messages: loader.messages, expanded: expanded, visible: visibleMessages)

        guard claimed.isEmpty == false else { return }

        Task { await loader.markRead(emailIDs: claimed) }
    }

    /// One message in the thread.
    ///
    /// Flat since the redesign — no `.messageCard()` — because the mock draws
    /// the conversation as one surface ruled by hairlines rather than as a
    /// stack of cards. The rule above each row does the separating the fill
    /// used to do; the separator is emitted by the caller so it can also sit
    /// above the "earlier messages" bar.
    ///
    /// Its own function rather than inline in the `ForEach`: with the find's
    /// two extra arguments the closure stopped type-checking in reasonable
    /// time, and the compiler said so.
    @ViewBuilder
    private func row(for message: MessageSnapshot, with scroller: ScrollViewProxy) -> some View {
        MessageView(
            message: message,
            isExpanded: isExpanded(message),
            isRemoteContentAllowed: isRemoteContentAllowed(message),
            wasRemoteContentBlocked: blockedRemoteContent.contains(message.id),
            blobs: blobs,
            downloadContext: downloadContext,
            isDeviceOffline: sync.isDeviceOffline,
            onToggle: { toggle(message) },
            onAllowRemoteContent: { allowRemoteContent(from: message) },
            onRemoteContentBlocked: { blockedRemoteContent.insert(message.id) },
            onPreview: { previewedAttachment = $0 },
            onCompose: { composing = $0 },
            onShowSource: { sourceMessage = message },
            onUnlock: { isUnlocking = true },
            onReact: { emoji in react(emoji, to: message) },
            onDiscardDraft: { discardDraft(message) },
            offersReplyAll: offersReplyAll(message),
            writtenBy: writersLine(
                writers[message.emailID], people: account?.people ?? [],
                isDraft: message.isDraft),
            translation: translation(of: message),
            find: isFinding ? find : nil,
            onCurrentMatchPositioned: { fraction in
                settle(on: message, at: fraction, with: scroller)
            }
        )
        // The policy lives outside SwiftUI's observation, so trusting a sender
        // has to invalidate the message that was showing the blocked notice.
        .id("\(message.id)-\(remoteContentRevision)")
        // A stable handle for the find to scroll to. The one above changes
        // whenever a sender is trusted, which is exactly what a scroll target
        // must not do.
        .id(message.id)
        // A low threshold on purpose: a card taller than the window is never
        // more than a fraction visible, and demanding half of it would mean a
        // long message could be read end to end and still count as unseen.
        .onScrollVisibilityChange(threshold: 0.05) { isVisible in
            if isVisible {
                visibleMessages.insert(message.id)
            } else {
                visibleMessages.remove(message.id)
            }

            markDisplayedAsRead()
        }
    }

    /// The subject an encrypted message protected, once opened; the row's
    /// otherwise. The server only ever sees the placeholder.
    private var shownSubject: String {
        loader.openedSubject ?? subject
    }

    /// The subject, at the size a subject deserves.
    ///
    /// The navigation bar has it too, but truncated to a column's width and at
    /// caption weight — which for the one line that says what a conversation is
    /// about is the wrong place to put it. Here it wraps, and the labels the
    /// conversation carries sit under it, so "where is this filed" is answered
    /// without opening a menu.
    @ViewBuilder
    private var header: some View {
        if loader.messages.isEmpty == false {
            VStack(alignment: .leading, spacing: 0) {
                subjectLine
                teamLines
                summary
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 14)
        }
    }

    private var subjectLine: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 10) {
                Text(shownSubject)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(palette.ink.color)
                    .fixedSize(horizontal: false, vertical: true)

                metaLine
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)

            // The star, where the mock draws it. It is in the More menu
            // too, and that is not a duplicate worth removing: the menu
            // entry is what carries the ⌘S shortcut, and this is what
            // makes the state visible without opening anything.
            headerStar
        }
    }

    /// What the conversation is filed under, and how long it is.
    @ViewBuilder
    private var metaLine: some View {
        let hasChips = loader.labels.isEmpty == false || loader.snoozedUntil != nil

        if hasChips || loader.messages.count > 1 {
            HStack(spacing: 6) {
                if let snoozedUntil = loader.snoozedUntil {
                    chip(
                        SnoozeMenu.badge(for: snoozedUntil), systemImage: "clock",
                        tint: theme.accentColor(in: colorScheme))
                }

                ForEach(loader.labels) { label in
                    chip(
                        // The server's name for a built-in one is English.
                        label.role?.displayName ?? label.name,
                        systemImage: label.role == nil ? "tag.fill" : "tray.fill",
                        tint: MailboxSidebarView.tint(
                            for: label.role,
                            accent: theme.accentColor(in: colorScheme))
                            ?? AvatarPalette.color(
                                for: label.labelID?.rawValue ?? label.name)
                    )
                }

                // Singular is never drawn rather than being written out: this
                // catalogue has no plural rules, and "1 messages" under the
                // subject of every two-party exchange is worse than silence.
                if loader.messages.count > 1 {
                    Text(.ui("\(loader.messages.count) messages"))
                        .font(.caption)
                        .foregroundStyle(palette.inkFaint.color)
                }
            }
        }
    }

    private var headerStar: some View {
        Button(action: toggleStar) {
            Image(systemName: isFlagged ? "star.fill" : "star")
                .font(.system(size: 17, weight: .semibold))
                // The palette's amber when set, and the faint ink when not, so
                // the control is discoverable rather than appearing only once
                // it has been used — the rule the list's star follows too.
                .foregroundStyle(isFlagged ? palette.star.color : palette.inkFaint.color)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(isFlagged ? .ui("Remove star") : .ui("Star")))
    }

    /// The rule between two messages.
    ///
    /// One device pixel rather than a `Divider`, which draws the system's
    /// separator grey — too dark on paper and too light on the near-black, the
    /// reason ``ThemePalette/line`` exists.
    private var separator: some View {
        Rectangle()
            .fill(palette.line.color)
            .frame(height: 1 / displayScale)
            .accessibilityHidden(true)
    }

    private var palette: ThemePalette {
        theme.palette(for: colorScheme)
    }

    private func chip(_ text: String, systemImage: String, tint: Color) -> some View {
        Label(text, systemImage: systemImage)
            .font(.caption2.weight(.medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint.opacity(0.14), in: Capsule())
    }

    /// Reply and forward, where a thumb is.
    ///
    /// These were in the More menu, which is two taps and a read for the two
    /// things anyone actually does with a message they have just finished
    /// reading.
    ///
    /// **Docked rather than floating glass, per the mock.** The redesign draws
    /// this as an edge-to-edge bar in the blur material with a top hairline:
    /// one filled Reply and the other two beside it. The floating capsules read
    /// as three equal choices; the message a reader has just finished has one
    /// obvious next action and two that are occasionally right, and the bar
    /// says so.
    ///
    /// **The Reply button only fills the width on a phone.** A full-bleed
    /// accent capsule across a column beside a page of mail is a block of solid
    /// colour the size of a paragraph, and it won the reader — which is the
    /// opposite of what a docked bar is for. On a separated layout the mock
    /// draws the three as a left-aligned row of ordinary buttons under the last
    /// message, so here Reply is sized by its own words and the other two sit
    /// next to it at the same height.
    @ViewBuilder
    private var replyBar: some View {
        if let newest = loader.newestToAnswer {
            let isRow = layout.isSeparated

            HStack(spacing: 8) {
                // Reply all only where it adds someone: on a message with one
                // recipient it does the same thing as Reply. Which of the two
                // is the large one is the person's setting (#20).
                let offersAll = offersReplyAll(newest)
                let allFirst = offersAll && replyAllFirst

                primaryReply(newest, all: allFirst, isRow: isRow)

                if offersAll {
                    secondaryAction(
                        allFirst ? .ui("Reply") : .ui("Reply all"),
                        systemImage: allFirst
                            ? "arrowshape.turn.up.left" : "arrowshape.turn.up.left.2",
                        isRow: isRow
                    ) {
                        composing = .reply(to: newest, all: allFirst == false)
                    }
                }

                secondaryAction(
                    .ui("Forward"), systemImage: "arrowshape.turn.up.right", isRow: isRow
                ) {
                    composing = .forward(newest)
                }

                // Everything sits at the leading edge on a wide pane, where
                // the mock puts the row under the last message; on a phone the
                // three fill the bar between them and there is nothing left to
                // push.
                if isRow { Spacer(minLength: 0) }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(alignment: .top) {
                // The material reaches into the home-indicator strip; the
                // hairline does not, because it marks where the mail stops
                // scrolling under the bar.
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .ignoresSafeArea(edges: .bottom)
                    .overlay(alignment: .top) { separator }
            }
        }
    }

    /// One of the two secondary replies.
    ///
    /// A 44pt circle where the bar is a phone's dock, and a 34pt rounded
    /// rectangle on the ink-tinted fill where it is the mock's inline row —
    /// the same shape and height as the Reply beside it, so the three read as
    /// one row of buttons with one of them emphasised rather than as a
    /// primary action with two satellites.
    private func secondaryAction(
        _ title: LocalizedStringResource, systemImage: String, isRow: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .labelStyle(.iconOnly)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.inkMuted.color)
                .frame(width: isRow ? 34 : 44, height: isRow ? 34 : 44)
                .background(
                    palette.sunken.color,
                    in: .rect(cornerRadius: isRow ? 8 : 22, style: .continuous))
        }
    }

    /// The one filled button of the bar.
    private func primaryReply(_ message: MessageSnapshot, all: Bool, isRow: Bool) -> some View {
        Button {
            composing = .reply(to: message, all: all)
        } label: {
            Label(
                all ? .ui("Reply all") : .ui("Reply"),
                systemImage: all ? "arrowshape.turn.up.left.2" : "arrowshape.turn.up.left"
            )
            .iconOnly(when: compactActions)
            .font(.subheadline.weight(.semibold))
            // Not assumed white: a pale user accent wants black on it, which
            // is what `accentInk` is derived to answer.
            .foregroundStyle(palette.accentInk.color)
            .padding(.horizontal, isRow ? 16 : 0)
            .frame(maxWidth: isRow ? nil : .infinity, minHeight: isRow ? 34 : 44)
            .background(
                palette.accent.color,
                in: .rect(cornerRadius: isRow ? 8 : 22, style: .continuous))
        }
    }

    /// Whether replying to everyone would reach anyone the plain reply misses.
    private func offersReplyAll(_ message: MessageSnapshot) -> Bool {
        message.offersReplyAll(own: loader.ownAddresses)
    }

    /// The actions a thread affords, in the order Gmail puts them.
    ///
    /// Two presentations, one definition. Collapsed they are navigation-bar
    /// items; separated they are the circular buttons of ``actionBar``, because
    /// a navigation bar is laid out in the column's bounds and not inside the
    /// pane's. The buttons themselves — and the keyboard shortcuts hanging off
    /// them — are written once below and rendered by whichever is on screen.
    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            archiveButton
            trashButton
            moreMenu
        }
    }

    /// The reader's own toolbar, at the top of the pane card.
    ///
    /// 32pt circular icon buttons in a 44pt row with a hairline under it, as
    /// the mock draws them. It is a `safeAreaInset`, so the thread starts
    /// *below* it and scrolls under it rather than beginning behind Archive —
    /// and it is filled with the pane's own surface for the same reason the
    /// list's header is: the mail passes underneath.
    private var actionBar: some View {
        HStack(spacing: 4) {
            Spacer(minLength: 0)

            archiveButton
            trashButton
            moreMenu
        }
        .buttonStyle(.plain)
        .menuStyle(.button)
        .labelStyle(.iconOnly)
        .font(.system(size: 16))
        .foregroundStyle(palette.inkMuted.color)
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(palette.surface.color)
        .overlay(alignment: .bottom) { separator }
    }

    private var archiveButton: some View {
        Button(action: archiveThread) {
            Label(.ui("Archive"), systemImage: "archivebox")
                .frame(width: 32, height: 32)
                .contentShape(.rect)
        }
        // Gmail's own letters throughout, so anyone arriving from it
        // keeps their muscle memory. Unmodified keys: a hardware
        // keyboard is the only way to reach them, and nothing here is
        // typing into a field.
        .keyboardShortcut("e", modifiers: [])
    }

    private var trashButton: some View {
        Button(action: trashThread) {
            Label(.ui("Trash"), systemImage: "trash")
                .frame(width: 32, height: 32)
                .contentShape(.rect)
        }
        // Not Gmail's "#": it needs shift on most layouts, so the plain
        // keypress would never arrive. ⌘⌫ is what a Mac keyboard user
        // reaches for to delete anyway.
        .keyboardShortcut(.delete, modifiers: .command)
    }

    private var moreMenu: some View {
        Menu {
            // Reply, reply-all and forward live in the bar at the bottom
            // now. They stay here as hidden shortcut targets only: a
            // `.keyboardShortcut` needs a control to hang off, and the bar's
            // buttons are not in a menu the shortcut system can reach.
            if let newest = loader.newestToAnswer {
                Section {
                    Button(.ui("Reply")) { composing = .reply(to: newest, all: false) }
                        .keyboardShortcut("r", modifiers: [])
                    if offersReplyAll(newest) {
                        Button(.ui("Reply all")) { composing = .reply(to: newest, all: true) }
                            .keyboardShortcut("a", modifiers: [])
                    }
                    Button(.ui("Forward")) { composing = .forward(newest) }
                        .keyboardShortcut("f", modifiers: [])
                }
            }

            Button {
                Task { await actions.setSpam(true, target) }
                leave()
            } label: {
                Label(.ui("Report spam"), systemImage: "exclamationmark.shield")
            }

            Button(action: pickLabels) {
                Label(.ui("Labels"), systemImage: "tag")
            }
            .keyboardShortcut("l", modifiers: [])

            Button(action: openFind) {
                Label(.ui("Find in conversation"), systemImage: "magnifyingglass")
            }
            // ⌘F everywhere, rather than Gmail's "/": the bar it opens is
            // a text field, and a bare letter that opens a text field is
            // one keystroke away from being typed into it.
            .keyboardShortcut("f", modifiers: .command)

            Menu {
                SnoozeMenu(
                    isSnoozed: loader.snoozedUntil != nil,
                    onPick: { until in
                        Task { await actions.snooze(target, until: until) }
                        // Snoozing takes the thread out of the inbox, so
                        // there is nothing left here to look at.
                        if until != nil { leave() }
                    },
                    onPickExact: { isPickingSnoozeDate = true }
                )
            } label: {
                Label(.ui("Snooze"), systemImage: "clock")
            }

            Button(action: markUnread) {
                Label(.ui("Mark as unread"), systemImage: "envelope.badge")
            }
            .keyboardShortcut("u", modifiers: [])

            Button(action: toggleStar) {
                Label(
                    isFlagged ? .ui("Remove star") : .ui("Star"),
                    systemImage: "star")
            }
            .keyboardShortcut("s", modifiers: [])

            if sync.pins != nil {
                Button(action: togglePin) {
                    Label(
                        isPinned ? .ui("Unpin") : .ui("Pin"),
                        systemImage: isPinned ? "pin.slash" : "pin")
                }
            }

            // The visible route to P6's second window. Absent rather than
            // disabled where the system cannot open one at all — an
            // iPhone, or an iPad with multitasking switched off.
            if supportsMultipleWindows {
                Button(action: openInNewWindow) {
                    Label(.ui("Open in new window"), systemImage: "macwindow.on.rectangle")
                }
            }
        } label: {
            Label(.ui("More"), systemImage: "ellipsis.circle")
                .frame(width: 32, height: 32)
                .contentShape(.rect)
        }
    }

    // MARK: - The actions, named once

    /// Each of these is called by a toolbar or More-menu button *and* by the
    /// matching ⌘ menu item, which is the whole point of naming them: a menu
    /// that re-typed `actions.archive(target)` followed by `dismiss()` would be
    /// a second implementation, and the day one of them stopped dismissing
    /// nobody would know which.

    /// For what takes the conversation out of its list.
    private func leave() {
        if let onLeave { onLeave() } else { dismiss() }
    }

    private func archiveThread() {
        Task { await actions.archive(target) }
        leave()
    }

    private func trashThread() {
        Task { await actions.trash(target) }
        leave()
    }

    private func markUnread() {
        Task { await actions.setSeen(false, target) }
        dismiss()
    }

    private func toggleStar() {
        Task { await actions.setFlagged(isFlagged == false, target) }
    }

    /// Pins without the list's "pin anyway?" question: from the reader the
    /// user is looking at the one conversation they mean.
    private func togglePin() {
        let pinning = isPinned == false
        sync.notePinned(pinning)
        Task {
            await actions.setPinned(pinning, target)
            await loader.reload()
        }
    }

    private func pickLabels() {
        isPickingLabels = true
    }

    /// Opens the exact-date picker rather than a preset.
    ///
    /// The presets are a submenu, and a menu bar item cannot be a submenu of a
    /// submenu without becoming unreachable by keyboard. The picker is the
    /// route that reaches every time the presets offer and every time they do
    /// not.
    private func snooze() {
        isPickingSnoozeDate = true
    }

    private func openInNewWindow() {
        openWindow(
            value: ThreadWindowValue(
                accountKey: accountKey, threadID: threadID, subject: subject))
    }

    /// The reader's half of the ⌘ menu bar, published while it is on screen.
    ///
    /// Nil-valued closures where the action genuinely has no target — a thread
    /// still loading has nothing to reply to — so the item is disabled rather
    /// than a button that quietly does nothing.
    private var messageCommands: MailMessageCommands {
        // Moves only when something the menu depends on moves. See
        // `MailMessageCommands.identity` — without it this value differs on
        // every body evaluation and the ⌘ menu is rebuilt each time, which
        // locks the interface outright.
        let identity = [
            threadID, accountKey, loader.messages.last?.id ?? "-",
            isFinding ? "finding" : "-",
        ].joined(separator: "#")

        var reply: (() -> Void)?
        var replyAll: (() -> Void)?
        var forward: (() -> Void)?

        if let newest = loader.newestToAnswer {
            reply = { composing = .reply(to: newest, all: false) }
            forward = { composing = .forward(newest) }

            // The same test the reply bar uses to decide whether to draw Reply
            // all at all: on a message with one recipient it does what Reply
            // does, and an item that duplicates its neighbour is noise.
            if offersReplyAll(newest) {
                replyAll = { composing = .reply(to: newest, all: true) }
            }
        }

        var openInWindow: (() -> Void)?

        if supportsMultipleWindows { openInWindow = { openInNewWindow() } }

        return MailMessageCommands(
            identity: identity,
            reply: reply,
            replyAll: replyAll,
            forward: forward,
            archive: { archiveThread() },
            trash: { trashThread() },
            markUnread: { markUnread() },
            isFlagged: isFlagged,
            toggleFlagged: { toggleStar() },
            pickLabels: { pickLabels() },
            snooze: { snooze() },
            find: { openFind() },
            openInNewWindow: openInWindow)
    }

    // MARK: - Handoff

    /// The activity type for "reading this conversation".
    ///
    /// Declared in `App/Info.plist` under `NSUserActivityTypes` as well;
    /// without that entry the system drops the activity silently and Handoff
    /// simply never appears on the other device, with nothing logged.
    public static let readingActivityType = "de.plmail.reading-thread"

    /// Ids, and only ids.
    ///
    /// A Handoff payload crosses to a device whose cache is not this one, so
    /// carrying anything but identifiers would be carrying a copy of the mail
    /// through iCloud to a client that can fetch it from the server it already
    /// has a credential for.
    public static let activityAccountKey = "accountKey"
    public static let activityThreadKey = "threadID"

    private func describeActivity(_ activity: NSUserActivity) {
        activity.title = subject
        activity.isEligibleForHandoff = true
        // **Not** eligible for search. Spotlight is indexed deliberately, from
        // the cache, by `App/MailSpotlightIndex.swift`; letting an activity
        // index the same conversation too would put a second, thinner copy of
        // it into system search that nothing ever removes.
        activity.isEligibleForSearch = false
        activity.isEligibleForPublicIndexing = false
        activity.userInfo = [
            Self.activityAccountKey: accountKey,
            Self.activityThreadKey: threadID,
        ]
        activity.requiredUserInfoKeys = [Self.activityAccountKey, Self.activityThreadKey]
        activity.targetContentIdentifier = "\(accountKey)#\(threadID)"
    }

    private var isFlagged: Bool {
        loader.messages.contains(where: \.isFlagged)
    }

    private var isPinned: Bool {
        loader.messages.contains(where: \.isPinned)
    }

    /// Sends a reaction and redraws from the store, which then holds the
    /// chips the server read back. A refusal shows as the actions' failure.
    private func react(_ emoji: String, to message: MessageSnapshot) {
        Task {
            let sent = await actions.react(
                emoji, emailID: EmailID(message.emailID), accountKey: message.accountKey,
                accountID: accountID, onUndone: { await loader.reload() })
            if sent { await loader.reload() }
        }
    }

    /// Without asking first, as the composer's own discard: Trash keeps it.
    private func discardDraft(_ message: MessageSnapshot) {
        let isOnlyMessage = loader.messages.count == 1

        Task {
            guard await loader.discardDraft(message) else {
                discardFailed = true
                return
            }
            if isOnlyMessage { dismiss() }
        }
    }

    private var target: ActionTarget {
        ActionTarget(
            threadID: threadID,
            accountKey: accountKey,
            accountID: accountID,
            emailIDs: focusIndex != nil
                ? [EmailID(rawValue: focusedEmailID ?? "")]
                : loader.messages.map { EmailID(rawValue: $0.emailID) }
        )
    }

    // MARK: - Find

    private func openFind() {
        find.update(messages: loader.messages)
        withAnimation(standardAnimation) { isFinding = true }
    }

    /// Closing empties the query as well as hiding the bar. A find bar that
    /// reopens still holding last week's word has remembered the wrong thing —
    /// and here it would also leave every message forced open on its quoted
    /// history.
    private func closeFind() {
        withAnimation(standardAnimation) {
            isFinding = false
            find.query = ""
        }
    }

    /// Brings the message holding a match into view.
    ///
    /// Coarse on purpose: this fires the moment the match changes, before the
    /// web view has had a chance to say where in its body the match actually
    /// sits. ``settle(on:at:with:)`` refines it when that answer arrives, and
    /// for a match in a header or a short message there is nothing to refine.
    private func reveal(_ match: ThreadFindMatch, with scroller: ScrollViewProxy) {
        // A match inside a fold opens the fold it is in.
        for case .fold(let indices) in foldItems
        where indices.contains(where: { loader.messages[$0].id == match.messageID }) {
            if let first = indices.min() { openedFolds.insert(loader.messages[first].id) }
        }

        // A match inside a collapsed message is a match nobody can see.
        expanded.insert(match.messageID)

        withAnimation(slowAnimation) {
            scroller.scrollTo(match.messageID, anchor: .top)
        }
    }

    /// Puts the match itself on screen, once its body has reported where it is.
    ///
    /// The fraction is the match's position down the body, and it is used as
    /// the scroll anchor for both ends: aligning the point *f* down the body
    /// with the point *f* down the viewport is not the same as putting the
    /// match at the top, but it does guarantee it is somewhere on screen, which
    /// is the only promise worth making with one number.
    private func settle(
        on message: MessageSnapshot, at fraction: CGFloat, with scroller: ScrollViewProxy
    ) {
        guard find.current?.messageID == message.id else { return }

        withAnimation(standardAnimation) {
            scroller.scrollTo(
                Self.bodyAnchor(message.id),
                anchor: UnitPoint(x: 0, y: min(max(fraction, 0), 1)))
        }
    }

    static func bodyAnchor(_ messageID: String) -> String { "find-body-\(messageID)" }

    // MARK: - State

    /// What the conversation draws, folds included, in the chosen order.
    /// See ``ConversationFold`` for the rules shared with web and Android.
    private var foldItems: [ConversationFold.Item] {
        if let focusIndex { return [.message(focusIndex)] }
        let messages = loader.messages
        let opened = Set(
            messages.indices.filter { openedFolds.contains(messages[$0].id) })
        return ConversationFold.items(
            count: messages.count,
            isKept: { messages[$0].isSeen == false || messages[$0].isDraft },
            opened: opened,
            newestFirst: newestFirst)
    }

    /// Where the focused email is, once the conversation has loaded.
    private var focusIndex: Int? {
        guard let focusedEmailID else { return nil }
        return loader.messages.firstIndex { $0.emailID == focusedEmailID }
    }

    /// The B2 card: overlapping avatars of who is inside, how many, the
    /// senders with their counts and the date range. No rule touches it; its
    /// own fill sets it apart. Opening it marks nothing read.
    private func foldCard(_ folded: [MessageSnapshot]) -> some View {
        let senders = FoldSenders(folded.map { ($0.fromName, $0.fromAddress) })
        let dates = folded.compactMap(\.receivedAt).sorted()

        return Button {
            guard
                let first = folded.min(by: {
                    ($0.receivedAt ?? .distantPast) < ($1.receivedAt ?? .distantPast)
                })
            else { return }
            withAnimation(slowAnimation) { _ = openedFolds.insert(first.id) }
        } label: {
            HStack(spacing: 12) {
                ZStack(alignment: .leading) {
                    ForEach(Array(senders.people.prefix(3).enumerated()), id: \.offset) {
                        offset, person in
                        SenderAvatar(name: person.name, address: person.address, diameter: 28)
                            .overlay(Circle().stroke(palette.surface.color, lineWidth: 2))
                            .offset(x: CGFloat(offset) * 16)
                    }
                }
                .frame(
                    width: 28 + CGFloat(min(senders.people.count, 3) - 1) * 16, alignment: .leading)

                VStack(alignment: .leading, spacing: 2) {
                    Text(.ui("\(folded.count) earlier messages"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.ink.color)
                    Text(senders.summary)
                        .font(.caption)
                        .foregroundStyle(palette.inkMuted.color)
                        .lineLimit(1)
                    if let first = dates.first, let last = dates.last {
                        Text(Self.dateRange(first, last))
                            .font(.caption2)
                            .foregroundStyle(palette.inkFaint.color)
                    }
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkFaint.color)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(palette.sunken.color, in: .rect(cornerRadius: 12))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text(.ui("Shows the folded messages")))
    }

    private static func isFold(_ item: ConversationFold.Item) -> Bool {
        if case .fold = item { return true }
        return false
    }

    private static func dateRange(_ first: Date, _ last: Date) -> String {
        let style = Date.FormatStyle(date: .abbreviated, time: .omitted)
        let start = first.formatted(style)
        let end = last.formatted(style)
        return start == end ? start : "\(start) – \(end)"
    }

    private func isExpanded(_ message: MessageSnapshot) -> Bool {
        expanded.contains(message.id)
    }

    private func toggle(_ message: MessageSnapshot) {
        if expanded.contains(message.id) {
            expanded.remove(message.id)
        } else {
            expanded.insert(message.id)
        }
    }

    /// Expands the newest message, plus anything still unread — a reply
    /// that arrived while an older one was open is what you came for.
    private func expandNewest() {
        guard expanded.isEmpty else { return }

        if let newest = loader.messages.last {
            expanded.insert(newest.id)
        }

        for message in loader.messages where message.isSeen == false {
            expanded.insert(message.id)
        }
    }

    private func isRemoteContentAllowed(_ message: MessageSnapshot) -> Bool {
        guard let sender = message.fromAddress else { return false }
        return remoteContent.isAllowed(sender: sender)
    }

    /// Allowing remote content is per sender, not per message: someone who
    /// trusts one newsletter trusts the next one from the same address,
    /// and asking every time trains people to always tap yes.
    private func allowRemoteContent(from message: MessageSnapshot) {
        guard let sender = message.fromAddress else { return }
        remoteContent.allow(sender: sender)
        remoteContentRevision += 1
        // The same list the web's "Always show images from this sender"
        // keeps (pl_mail#934).
        Task { await sync.trustedSenders.trust(sender) }
    }

    @ViewBuilder
    private var statusOverlay: some View {
        if loader.messages.isEmpty {
            if loader.isLoading {
                ProgressView()
            } else if let message = loader.errorMessage {
                ContentUnavailableView {
                    Label(
                        "Couldn't load this conversation", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(message)
                } actions: {
                    Button(.ui("Try again")) { Task { await loader.load() } }
                }
            }
        }
    }
}

/// What a download needs beyond the blob cache itself.
struct DownloadContext {
    let accountID: AccountID
    let client: JMAPClient
    let credential: Credential

    /// Fetches a part's bytes, resolving the download URL from the live
    /// session rather than constructing it.
    func data(for attachment: AttachmentSnapshot, blobs: BlobCache) async -> Data? {
        guard let url = try? await file(for: attachment, blobs: blobs) else { return nil }
        return try? Data(contentsOf: url)
    }

    func file(for attachment: AttachmentSnapshot, blobs: BlobCache) async throws -> URL {
        try await file(
            blobID: attachment.blobID,
            name: attachment.name,
            type: attachment.type,
            blobs: blobs)
    }

    /// Any blob by id, not only an attachment.
    ///
    /// The message's own `blobId` is a blob like any other, but it has no
    /// ``AttachmentSnapshot`` to hang off. Routing both through here rather
    /// than giving the source sheet its own download keeps one cache, one
    /// in-flight table and one eviction policy — two would race for the same
    /// file on disk.
    func file(
        blobID: String, name: String?, type: String, blobs: BlobCache
    ) async throws -> URL {
        let session = try await client.session()

        return try await blobs.file(
            blobID: BlobID(blobID),
            accountID: accountID,
            name: name,
            type: type,
            downloadURL: session.downloadURL,
            credential: credential
        )
    }
}

#endif

import AppIntents
import PLMailCore
import SwiftUI
import WidgetKit

/// One list of the mailbox, as the "Edit Widget" choice offers it (#29).
///
/// Read from what the app wrote, never from the network: a widget runs in a
/// process of its own on the system's schedule, and one that reached for a
/// server on a NAS would show a spinner whenever its owner is not at home.
struct MailListEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "List"
    static let defaultQuery = MailListQuery()

    let id: String
    let name: String
    let detail: String?
    let symbolName: String

    init(_ list: SharedMailList) {
        id = list.id
        name = list.name
        detail = list.detail
        symbolName = list.symbolName
    }

    /// The user's own words: nothing here to look up in a catalogue.
    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(name)", subtitle: detail.map { "\($0)" },
            image: .init(systemName: symbolName))
    }
}

struct MailListQuery: EntityQuery {
    private var offered: [SharedMailList] { SharedMailStore.readLists()?.lists ?? [] }

    func entities(for identifiers: [String]) async throws -> [MailListEntity] {
        offered.filter { identifiers.contains($0.id) }.map(MailListEntity.init)
    }

    /// What "Edit Widget" names while nothing has been picked: the list that is
    /// on screen, rather than the word "List".
    func defaultResult() async -> MailListEntity? {
        SharedMailStore.readLists()?.list(nil).map(MailListEntity.init)
    }

    func suggestedEntities() async throws -> IntentItemCollection<MailListEntity> {
        IntentItemCollection(
            sections: SharedMailList.Group.allCases.compactMap { group in
                let items = offered.filter { $0.group == group }
                guard items.isEmpty == false else { return nil }
                return IntentItemSection(
                    group.title, items: items.map { IntentItem(MailListEntity($0)) })
            })
    }
}

struct ChooseMailListIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Choose a list"
    static let description = IntentDescription("The inbox, folder or label the widget shows.")

    /// None until one is picked, and then the inbox is shown.
    @Parameter(title: "List")
    var list: MailListEntity?
}

// MARK: - Timeline

struct MailEntry: TimelineEntry {
    let date: Date
    /// Nil before a server is connected.
    let list: SharedMailList?
    let updatedAt: Date?
}

struct MailProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> MailEntry {
        MailEntry(date: .now, list: .example, updatedAt: .now)
    }

    func snapshot(for intent: ChooseMailListIntent, in context: Context) async -> MailEntry {
        let entry = entry(for: intent)
        // The gallery shows what the widget is for, also before signing in.
        return context.isPreview && entry.list == nil ? placeholder(in: context) : entry
    }

    func timeline(
        for intent: ChooseMailListIntent, in context: Context
    ) async -> Timeline<MailEntry> {
        let entry = entry(for: intent)
        if let id = entry.list?.id { SharedMailStore.noteShown(id) }

        // Ask again in fifteen minutes, matching the app's own background
        // refresh. Asking more often would not produce fresher mail — the app
        // is what writes it, and it says so when it has.
        return Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(15 * 60)))
    }

    private func entry(for intent: ChooseMailListIntent) -> MailEntry {
        let state = SharedMailStore.readLists()
        return MailEntry(
            date: .now, list: state?.list(intent.list?.id), updatedAt: state?.updatedAt)
    }
}

// MARK: - Drawing

struct MailWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: MailEntry

    var body: some View {
        switch family {
        case .accessoryCircular:
            Gauge(value: 0) {
                Text(unread, format: .number)
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .widgetURL(listURL)

        case .accessoryInline:
            summary.widgetURL(listURL)

        case .systemSmall:
            counter.widgetURL(listURL)

        default:
            list
        }
    }

    // MARK: The list

    private var list: some View {
        VStack(alignment: .leading, spacing: 6) {
            header

            if let rows = entry.list?.rows, rows.isEmpty == false {
                // As many as fit, whole ones: how tall a widget is depends on
                // the device, and how tall a row is on the text size.
                ViewThatFits(in: .vertical) {
                    ForEach(counts(upTo: rows.count), id: \.self) { count in
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(rows.prefix(count)) { row($0) }
                        }
                    }
                }
            } else {
                Text(emptyLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func counts(upTo count: Int) -> [Int] { Array((1...count).reversed()) }

    private var header: some View {
        HStack(spacing: 6) {
            link(to: listURL) {
                HStack(spacing: 6) {
                    Image(systemName: entry.list?.symbolName ?? "envelope")
                        .foregroundStyle(.tint)
                    Text(verbatim: entry.list?.name ?? "plMail")
                        .fontWeight(.semibold)
                        .lineLimit(1)
                    if unread > 0 {
                        Text(unread, format: .number)
                            .foregroundStyle(.secondary)
                            .contentTransition(.numericText())
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: spokenHeading))
            }

            Spacer(minLength: 4)

            if entry.list != nil {
                link(to: WidgetLink.compose.url) {
                    Image(systemName: "square.and.pencil")
                        .foregroundStyle(.tint)
                        .accessibilityLabel(Text(.core("New message")))
                }
            }
        }
        .font(.subheadline)
    }

    private func row(_ row: SharedMailRow) -> some View {
        link(to: WidgetLink.thread(accountKey: row.accountKey, threadID: row.threadID).url) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    if row.isUnread {
                        Circle().fill(.tint).frame(width: 6, height: 6)
                            .accessibilityLabel(Text(.core("Unread")))
                    }
                    Text(verbatim: row.sender)
                        .fontWeight(row.isUnread ? .semibold : .regular)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(verbatim: time(of: row.receivedAt))
                        .foregroundStyle(.secondary)
                }
                subject(of: row)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .font(.caption)
            // Somebody else's words: not on a locked screen.
            .privacySensitive()
            .accessibilityElement(children: .combine)
        }
    }

    private func subject(of row: SharedMailRow) -> Text {
        row.subject.isEmpty ? Text(.core("(no subject)")) : Text(verbatim: row.subject)
    }

    /// The time today, the day before that.
    private func time(of date: Date) -> String {
        Calendar.current.isDate(date, inSameDayAs: entry.date)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.day().month(.abbreviated))
    }

    @ViewBuilder
    private func link(to url: URL?, @ViewBuilder label: () -> some View) -> some View {
        if let url {
            Link(destination: url, label: label)
        } else {
            label()
        }
    }

    // MARK: The count

    private var counter: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: entry.list?.symbolName ?? "envelope.fill")
                    .foregroundStyle(.tint)
                Text(verbatim: entry.list?.name ?? "plMail")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }

            Text(unread, format: .number)
                .font(.system(size: 34, weight: .semibold, design: .rounded))
                .contentTransition(.numericText())

            Text(unreadLabel)
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer(minLength: 0)

            // Said outright rather than implied. A widget is refreshed on
            // the system's schedule, not the app's, so a count with no age
            // on it will eventually be wrong with total confidence.
            footnote
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var unread: Int { entry.list?.unread ?? 0 }

    private var listURL: URL? {
        entry.list.flatMap { FeedID(rawValue: $0.id) }.flatMap { WidgetLink.list($0).url }
    }

    private var spokenHeading: String {
        guard let list = entry.list else { return "plMail" }
        let count = unread
        guard count > 0 else { return list.name }
        return "\(list.name), \(String(localized: .core("\(count) unread")))"
    }

    /// Why there are no rows, which is one of four different things and never
    /// a plain zero.
    ///
    /// Without an App Group — every build signed by a free Apple ID — this
    /// extension cannot see the app's mail at all, and "Nothing here" would be
    /// a lie: the mail may well be piling up.
    private var emptyLine: LocalizedStringResource {
        if SharedMailStore.isShared == false { return .core("Needs a paid developer account") }
        guard let list = entry.list else { return .core("Open plMail to sign in") }
        return list.rows == nil
            ? .core("Open plMail once to load this list") : .core("Nothing here")
    }

    private var footnote: Text {
        guard SharedMailStore.isShared, let updatedAt = entry.updatedAt, entry.list != nil else {
            return Text(emptyLine)
        }

        // Verbatim: a formatted date is already in the reader's locale, and
        // putting it through the catalogue would ask for a key that changes
        // every minute.
        return Text(verbatim: updatedAt.formatted(.relative(presentation: .named)))
    }

    /// Two keys rather than one with a count in it.
    ///
    /// The number is drawn above this in its own oversized digit, so the words
    /// must not repeat it — and a language whose plural rules are not English's
    /// needs the two forms separately anyway.
    private var unreadLabel: LocalizedStringResource {
        unread == 1 ? .core("unread message") : .core("unread messages")
    }

    private var summary: Text {
        // The product name, and therefore never translated.
        guard SharedMailStore.isShared, entry.list != nil else { return Text(verbatim: "plMail") }

        let count = unread
        return count == 0 ? Text(.core("No unread mail")) : Text(.core("\(count) unread"))
    }
}

struct PLMailWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: SharedMailStore.widgetKind, intent: ChooseMailListIntent.self,
            provider: MailProvider()
        ) { entry in
            MailWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName(String(localized: .core("Mail")))
        .description(String(localized: .core("An inbox, a folder or a label of your choice.")))
        .supportedFamilies([
            .systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryInline,
        ])
    }
}

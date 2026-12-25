import Foundation
public import JMAPKit
import Observation

/// One connection, folder by folder: to choose files to attach, or a place to
/// save one (#38).
@MainActor
@Observable
public final class ConnectionBrowser {
    public enum Purpose: Sendable {
        case attaching
        /// Only what can hold a file is listed.
        case saving
    }

    /// A photo library's places by id (pl_mail's Immich driver).
    private static let timeline = "timeline"
    private static let albums = "albums"
    private static let people = "people"

    public let source: IntegrationInfo
    public let purpose: Purpose

    /// The folders opened, outermost first; the top level is not among them.
    public private(set) var path: [IntegrationEntry] = []
    public private(set) var entries: [IntegrationEntry] = []
    public private(set) var shortcuts: [IntegrationEntry] = []
    public private(set) var months: [IntegrationMonth] = []
    /// The month the library is open at, when the date bar opened it.
    public private(set) var month: IntegrationMonth?
    /// What was searched for; nil outside a search.
    public private(set) var searched: String?
    public private(set) var canSearch = false
    public private(set) var isLoading = false
    /// Why the folder could not be read, in the service's words.
    public private(set) var errorMessage: String?
    /// Ticked files, in the order they were. They survive moving between
    /// folders, so files from two places go in one attach.
    public private(set) var chosen: [IntegrationEntry] = []

    /// What is typed. Nothing is asked until ``search()``: a photo search is a
    /// request to the service and not worth one for every letter.
    public var query = ""

    private var nextCursor: String?
    private let connections: Connections
    private var loading: Task<Void, Never>?

    public init(source: IntegrationInfo, purpose: Purpose, connections: Connections) {
        self.source = source
        self.purpose = purpose
        self.connections = connections
    }

    public var hasMore: Bool { nextCursor != nil }
    public var isSearchingPeople: Bool { path.last?.id == Self.people }
    /// Out of a search, out of a month, or one folder up.
    public var canGoBack: Bool { searched != nil || month != nil || path.isEmpty == false }
    /// Whether nothing is nested here, so that each row is itself the choice.
    public var isFlat: Bool { source.destinationKind != .folder }

    /// The first listing: the top level, or for a save where the last one
    /// went.
    public func start() {
        guard purpose == .saving else { return load() }

        loading?.cancel()
        isLoading = true
        loading = Task { await openLastDestination() }
    }

    private func openLastDestination() async {
        let last = source.lastDestination ?? source.defaultDestination

        if isFlat == false, let last, last.isEmpty == false,
            let page = try? await connections.browse(
                source, folderID: last, cursor: nil, query: nil)
        {
            guard Task.isCancelled == false else { return }
            path = Array(page.breadcrumb.dropFirst())
            show(page)
            return
        }

        // Gone since, or never chosen: the top. A photo library opens on its
        // photos, and what can hold one is a jump away.
        await read()
        if source.destinationKind == .album,
            let albums = shortcuts.first(where: { $0.id == Self.albums }),
            Task.isCancelled == false
        {
            path = [albums]
            isLoading = true
            await read()
        }
    }

    // MARK: - Moving about

    public func open(_ folder: IntegrationEntry) {
        move { path.append(folder) }
    }

    /// Back to a folder of the path, or with nil to the top.
    public func open(ancestor: IntegrationEntry?) {
        move {
            guard let ancestor, let index = path.firstIndex(of: ancestor) else {
                path = []
                return
            }
            path = Array(path[...index])
        }
    }

    public func back() {
        guard canGoBack else { return }
        let leavesFolder = searched == nil && month == nil
        move { if leavesFolder { path.removeLast() } }
    }

    /// A jump the service offers, from the top and not from inside the folder
    /// that is open; nil is a photo library's whole timeline.
    public func openShortcut(_ shortcut: IntegrationEntry?) {
        move { path = shortcut.map { [$0] } ?? [] }
    }

    public func openMonth(_ month: IntegrationMonth) {
        move(month: month) { path = [] }
    }

    /// Searches within the open folder; nothing typed ends a search.
    public func search() {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard term != searched ?? "" else { return }
        move(searched: term.isEmpty ? nil : term) {}
    }

    /// Somewhere else in the connection. A search and a month are places too,
    /// so both end.
    private func move(
        searched: String? = nil, month: IntegrationMonth? = nil, _ change: () -> Void
    ) {
        change()
        self.searched = searched
        query = searched ?? ""
        self.month = month
        entries = []
        nextCursor = nil
        load()
    }

    // MARK: - Reading

    /// Reads the open place again, after an error.
    public func load() {
        loading?.cancel()
        errorMessage = nil
        isLoading = true
        loading = Task { await read() }
    }

    public func loadMore() {
        guard hasMore, isLoading == false else { return }
        isLoading = true
        loading = Task { await read(further: true) }
    }

    public func stop() {
        loading?.cancel()
    }

    /// For tests: until what is being read has been.
    func settle() async {
        while let task = loading, isLoading { await task.value }
    }

    private func read(further: Bool = false) async {
        do {
            let page = try await connections.browse(
                source,
                // A month is a place in the timeline, which has an id of its own.
                folderID: path.last?.id ?? month.map { _ in Self.timeline },
                cursor: further ? nextCursor : month?.cursor,
                query: searched)
            guard Task.isCancelled == false else { return }
            show(page, further: further)
        } catch {
            guard Task.isCancelled == false else { return }
            errorMessage = Connections.reason(for: error)
            isLoading = false
        }
    }

    private func show(_ page: IntegrationBrowse.Result, further: Bool = false) {
        let listed =
            purpose == .saving
            ? page.entries.filter { $0.isFolder && $0.isPerson == false } : page.entries
        // A photo that arrived meanwhile pushes the last one of a page onto the
        // next, and a list with one id twice draws neither right.
        let known = further ? Set(entries.map(\.id)) : []
        entries = (further ? entries : []) + listed.filter { known.contains($0.id) == false }
        nextCursor = page.nextCursor
        errorMessage = nil
        isLoading = false
        canSearch = page.canSearch && purpose == .attaching
        // An album list names none, and there must be a way back out of it.
        if page.shortcuts.isEmpty == false { shortcuts = page.shortcuts }
        if further == false { months = purpose == .attaching ? page.buckets : [] }
    }

    // MARK: - Choosing

    public func isChosen(_ file: IntegrationEntry) -> Bool {
        chosen.contains { $0.id == file.id }
    }

    public func toggle(_ file: IntegrationEntry) {
        if isChosen(file) {
            chosen.removeAll { $0.id == file.id }
        } else {
            chosen.append(file)
        }
    }

    /// Where a save would go now: the open folder, the top as an empty id.
    public var destination: String { path.last?.id ?? "" }

    /// The files under the day they are from, in the service's order. A search
    /// comes by relevance, where a heading per photo would be all there is.
    public func days(in calendar: Calendar = .current) -> [PhotoDay] {
        let photos = entries.filter { $0.isFolder == false }
        guard searched == nil else { return [PhotoDay(id: 0, day: nil, photos: photos)] }

        var days: [PhotoDay] = []
        for photo in photos {
            let day = photo.modifiedAt.map(calendar.startOfDay)
            if let last = days.indices.last, days[last].day == day {
                days[last].photos.append(photo)
            } else {
                days.append(PhotoDay(id: days.count, day: day, photos: [photo]))
            }
        }
        return days
    }

    public struct PhotoDay: Identifiable, Hashable, Sendable {
        public var id: Int
        /// Nil for photos without a date.
        public var day: Date?
        public var photos: [IntegrationEntry]
    }
}

extension IntegrationMonth {
    /// "October 2019" in the app's language, or as the server named it.
    public var displayName: String {
        guard let month, let date = try? Date("\(month)-01T00:00:00Z", strategy: .iso8601) else {
            return title.isEmpty ? label : title
        }
        var style = Date.FormatStyle.dateTime.month(.wide).year()
        style.timeZone = .gmt
        return date.formatted(style)
    }
}

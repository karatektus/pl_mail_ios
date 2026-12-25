import JMAPKit

/// Which calendars an event can go in, as the event editor offers them.
extension [CalendarSnapshot] {
    /// Where a new event starts out: the default calendar, or the only one
    /// there is, and otherwise none, so that nobody finds an event later in a
    /// calendar they did not pick (pl_mail#911).
    ///
    /// A calendar hidden from the views does not count while one is shown: an
    /// event saved there would seem to have disappeared.
    public var forNewEvent: CalendarSnapshot? {
        let shown = filter(\.isVisible)
        let offered = shown.isEmpty ? self : shown

        return offered.first(where: \.isDefault) ?? (offered.count == 1 ? offered.first : nil)
    }

    /// The list without the hidden calendars, except those in `kept`: the one
    /// an event is on already, and the one just chosen.
    public func offered(showingHidden: Bool, keeping kept: [CalendarID?]) -> [CalendarSnapshot] {
        filter { showingHidden || $0.isVisible || kept.contains($0.calendarID) }
    }
}

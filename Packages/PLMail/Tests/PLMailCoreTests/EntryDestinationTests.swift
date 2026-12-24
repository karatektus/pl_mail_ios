import Foundation
import JMAPKit
import Testing

@testable import PLMailCore

/// Where new events and contacts go (#35).
@Suite("Entry destinations")
struct EntryDestinationTests {
    private func calendar(
        _ id: String, isDefault: Bool = false, isVisible: Bool = true
    ) -> CalendarSnapshot {
        var calendar = CalendarSnapshot(accountKey: "a", calendarID: CalendarID(id), name: id)
        calendar.isDefault = isDefault
        calendar.isVisible = isVisible

        return calendar
    }

    @Test("A new event starts on the default or the only calendar, and otherwise on none")
    func newEvent() {
        #expect([calendar("1"), calendar("2", isDefault: true)].forNewEvent?.name == "2")
        #expect([calendar("1")].forNewEvent?.name == "1")
        #expect([calendar("1"), calendar("2")].forNewEvent == nil)
        #expect([CalendarSnapshot]().forNewEvent == nil)

        let hiddenDefault = calendar("2", isDefault: true, isVisible: false)
        #expect([calendar("1"), hiddenDefault].forNewEvent?.name == "1")
        #expect([hiddenDefault].forNewEvent?.name == "2")
    }

    @Test("Hidden calendars are left out until asked for, except the event's own")
    func hiddenCalendars() {
        let all = [calendar("1"), calendar("2", isVisible: false), calendar("3", isVisible: false)]

        #expect(all.offered(showingHidden: false, keeping: [nil]).map(\.name) == ["1"])
        #expect(
            all.offered(showingHidden: false, keeping: [CalendarID("3")]).map(\.name) == ["1", "3"])
        #expect(all.offered(showingHidden: true, keeping: []).count == 3)
    }

    private func book(
        _ id: String, isDefault: Bool = false, mayWrite: Bool = true
    )
        -> ContactBook.Book
    {
        ContactBook.Book(
            accountID: AccountID("local"), accountName: "me",
            addressBook: AddressBook(
                id: id, name: id, isDefault: isDefault,
                myRights: .init(mayRead: true, mayWrite: mayWrite)))
    }

    @Test("plMail's own address book takes new contacts only while it is the default")
    func newContact() {
        let own = book("plmail", isDefault: true)
        #expect(ContactBook.destination(in: [own])?.addressBook.id == "plmail")

        // Synced books only: the server takes the default away from it.
        let refused = book("plmail")
        #expect(ContactBook.destination(in: [refused]) == nil)
        #expect(ContactBook.destination(in: [refused, book("5", mayWrite: false)]) == nil)
        #expect(ContactBook.destination(in: [refused, book("5")])?.addressBook.id == "5")
    }
}

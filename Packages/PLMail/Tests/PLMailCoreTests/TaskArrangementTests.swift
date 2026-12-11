import Foundation
import JMAPKit
import Testing

@testable import PLMailCore

@Suite("Arranging tasks")
struct TaskArrangementTests {
    private let account = AccountID("local")
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return c
    }
    private var today: Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 15))!
    }

    private func entry(_ task: JMAPTask) -> TaskArrangement.Entry {
        .init(accountID: account, task: task)
    }

    @Test("My Day: overdue, then today, then finished today; steps never stand alone")
    func myDay() {
        let entries = [
            entry(JMAPTask(id: "1", taskListID: "L", title: "Late", due: "2026-12-09T00:00:00")),
            entry(JMAPTask(id: "2", taskListID: "L", title: "Now", due: "2026-12-11T00:00:00")),
            entry(JMAPTask(id: "3", taskListID: "L", title: "Later", due: "2026-12-20T00:00:00")),
            entry(
                JMAPTask(id: "4", taskListID: "L", title: "Starts", start: "2026-12-11T09:00:00")),
            entry(
                JMAPTask(
                    id: "5", taskListID: "L", title: "Did it", due: "2026-12-11T00:00:00",
                    progress: JMAPTask.completed, progressUpdated: today)),
            entry(JMAPTask(id: "6", taskListID: "L", title: "Step", parentID: "2")),
        ]
        let sections = TaskArrangement.sections(
            view: .myDay, lists: [account: [TaskList(id: "L", name: "Home")]], entries: entries,
            today: today, calendar: calendar)
        #expect(sections.map(\.kind) == [.overdue, .today, .done])
        #expect(sections[0].rows.map(\.task.id) == ["1"])
        #expect(sections[1].rows.map(\.task.id) == ["2", "4"])
        #expect(sections[1].rows[0].steps.map(\.id) == ["6"])
        #expect(sections[1].rows[0].listName == "Home")
        #expect(sections[2].rows.map(\.task.id) == ["5"])
    }

    @Test("a list: open in order, then done; other lists stay out")
    func list() {
        let entries = [
            entry(JMAPTask(id: "1", taskListID: "L", title: "B", sortOrder: 2)),
            entry(JMAPTask(id: "2", taskListID: "L", title: "A", sortOrder: 1)),
            entry(JMAPTask(id: "3", taskListID: "L", title: "Done", progress: JMAPTask.completed)),
            entry(JMAPTask(id: "4", taskListID: "M", title: "Elsewhere")),
        ]
        let sections = TaskArrangement.sections(
            view: .list(accountID: account, listID: "L"), lists: [:], entries: entries,
            today: today, calendar: calendar)
        #expect(sections.map(\.kind) == [.open, .done])
        #expect(sections[0].rows.map(\.task.id) == ["2", "1"])
        #expect(sections[0].rows[0].listName == nil)
    }

    @Test("an edit sends only what changed")
    func patch() {
        let original = JMAPTask(
            id: "1", taskListID: "L", title: "Buy milk", due: "2026-12-11T00:00:00",
            showWithoutTime: true)
        var edit = TasksService.Edit(original)
        #expect(edit.patch(from: original).isEmpty)
        edit.title = "Buy oat milk"
        edit.dueDay = nil
        let patch = edit.patch(from: original)
        #expect(patch["title"] == .string("Buy oat milk"))
        #expect(patch["due"] == .null)
        #expect(patch["description"] == nil)
        #expect(patch["taskListIds"] == nil)
    }

    @Test("a task decodes the server's shape")
    func decodes() throws {
        let json = """
            {"id":"2","taskListIds":{"1":true},"title":"Step","description":"","due":null,
             "showWithoutTime":false,"progress":"completed","progressUpdated":"2026-12-11T10:00:00Z",
             "recurrenceRule":{"@type":"RecurrenceRule","frequency":"weekly"},
             "alerts":{"a":{"trigger":{"@type":"AbsoluteTrigger","when":"2026-12-12T08:00:00Z"}}},
             "plmail.org:parentId":"1"}
            """
        let task = try JSONDecoder().decode(JMAPTask.self, from: Data(json.utf8))
        #expect(task.taskListID == "1" && task.parentID == "1" && task.isDone)
        #expect(task.repeatFrequency == "weekly")
        #expect(task.remindAt != nil && task.progressUpdated != nil)
    }
}

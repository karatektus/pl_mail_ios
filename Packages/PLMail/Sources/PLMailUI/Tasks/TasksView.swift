#if os(iOS)

import JMAPKit
public import PLMailCore
public import SwiftUI

/// Task lists, tasks and My Day (#10), as the Android app draws them: My Day
/// and each list as chips across the top, the view's sections below, a field
/// at the bottom that adds to what is open.
public struct TasksView: View {
    let service: TasksService

    @State private var view: TaskView = .myDay
    @State private var newTitle = ""
    @State private var editing: TaskRow?
    @FocusState private var isAdding: Bool
    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(service: TasksService) {
        self.service = service
    }

    private var accent: Color { theme.accentColor(in: colorScheme) }

    public var body: some View {
        let sections = service.sections(for: view)

        VStack(spacing: 0) {
            viewChips
            List {
                if sections.isEmpty, service.isLoading == false {
                    emptyState
                }
                ForEach(sections) { section in
                    Section {
                        ForEach(section.rows) { row in
                            rowView(row)
                        }
                    } header: {
                        Text(Self.title(of: section.kind))
                    }
                }
            }
            .listStyle(.plain)
            .refreshable { await service.refresh() }
            addBar
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await service.refresh() }
        .sheet(item: $editing) { row in
            NavigationStack {
                TaskEditorView(service: service, row: row)
            }
            .themedSheet(theme, reduceMotion: reduceMotion)
        }
        .alert(
            .ui("Couldn't save the task"),
            isPresented: Binding(
                get: { service.failure != nil }, set: { if $0 == false { service.failure = nil } })
        ) {
            Button(.ui("OK"), role: .cancel) {}
        } message: {
            Text(verbatim: service.failure ?? "")
        }
    }

    private var title: String {
        switch view {
        case .myDay: String(localized: LocalizedStringResource.ui("My Day"))
        case .list(let accountID, let listID):
            service.lists[accountID]?.first { $0.id == listID }?.name
                ?? String(localized: LocalizedStringResource.ui("Tasks"))
        }
    }

    // MARK: - Views

    private var viewChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(
                    .myDay, label: String(localized: LocalizedStringResource.ui("My Day")),
                    symbol: "sun.max")
                ForEach(service.orderedLists, id: \.list.id) { entry in
                    chip(
                        .list(accountID: entry.accountID, listID: entry.list.id),
                        label: entry.list.name,
                        symbol: entry.list.isSynced ? "arrow.triangle.2.circlepath" : "list.bullet")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    private func chip(_ target: TaskView, label: String, symbol: String) -> some View {
        let isSelected = view == target
        return Button {
            view = target
        } label: {
            Label(label, systemImage: symbol)
                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    Capsule().fill(isSelected ? accent.opacity(0.18) : Color.secondary.opacity(0.1))
                )
                .foregroundStyle(isSelected ? accent : .primary)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func rowView(_ row: TaskRow) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Button {
                Task {
                    await service.setDone(
                        row.task.isDone == false, accountID: row.accountID, taskID: row.task.id)
                }
            } label: {
                Image(systemName: row.task.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(row.task.isDone ? accent : .secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                Text(row.task.isDone ? .ui("Mark as not done") : .ui("Mark as done")))

            VStack(alignment: .leading, spacing: 3) {
                Text(row.task.title)
                    .strikethrough(row.task.isDone)
                    .foregroundStyle(row.task.isDone ? .secondary : .primary)
                details(row)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .onTapGesture { editing = row }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: Text(.ui("Edit"))) { editing = row }
        .swipeActions(edge: .trailing) {
            Button(.ui("Delete"), systemImage: "trash", role: .destructive) {
                Task { await service.delete(accountID: row.accountID, taskID: row.task.id) }
            }
        }
    }

    @ViewBuilder
    private func details(_ row: TaskRow) -> some View {
        let due = row.dueDay.flatMap { Calendar.current.date(from: $0) }
        let parts = HStack(spacing: 10) {
            if let due {
                Label(due.formatted(.dateTime.day().month(.abbreviated)), systemImage: "calendar")
                    .foregroundStyle(row.isOverdue ? Color.red : .secondary)
            }
            if row.steps.isEmpty == false {
                Label("\(row.stepsDone)/\(row.steps.count)", systemImage: "checklist")
            }
            if row.task.repeatFrequency != nil {
                Image(systemName: "repeat")
                    .accessibilityLabel(Text(.ui("Repeats")))
            }
            if row.task.remindAt != nil {
                Image(systemName: "bell")
                    .accessibilityLabel(Text(.ui("Reminder")))
            }
            if let list = row.listName {
                Text(list)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .labelStyle(.titleAndIcon)

        if due != nil || row.steps.isEmpty == false || row.task.repeatFrequency != nil
            || row.task.remindAt != nil || row.listName != nil
        {
            parts
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: view == .myDay ? "sun.max" : "checkmark.circle")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text(view == .myDay ? .ui("Nothing due today.") : .ui("No tasks in this list."))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
        .listRowSeparator(.hidden)
    }

    private var addBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "plus")
                .foregroundStyle(accent)
            TextField(
                view == .myDay ? .ui("Add a task for today") : .ui("Add a task"), text: $newTitle
            )
            .focused($isAdding)
            .submitLabel(.done)
            .onSubmit(add)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private func add() {
        let title = newTitle
        guard title.trimmingCharacters(in: .whitespaces).isEmpty == false else { return }
        newTitle = ""
        let target: (AccountID, String?, Date?)? =
            switch view {
            case .myDay:
                // Today's, on the list new tasks land on.
                service.orderedLists.first.map { ($0.accountID, $0.list.id, Date.now) }
            case .list(let accountID, let listID):
                (accountID, listID, nil)
            }
        guard let target else { return }
        Task {
            await service.create(
                title: title, accountID: target.0, listID: target.1, dueDay: target.2)
        }
        isAdding = true
    }

    static func title(of kind: TaskSection.Kind) -> LocalizedStringResource {
        switch kind {
        case .overdue: .ui("Overdue")
        case .today: .ui("Today")
        case .open: .ui("Tasks")
        case .done: .ui("Completed")
        }
    }
}

/// One task's details: title, notes, due day, list, steps.
struct TaskEditorView: View {
    let service: TasksService
    let row: TaskRow

    @State private var edit: TasksService.Edit
    @State private var hasDue: Bool
    @State private var newStep = ""
    @Environment(\.dismiss) private var dismiss

    init(service: TasksService, row: TaskRow) {
        self.service = service
        self.row = row
        let edit = TasksService.Edit(row.task)
        _edit = State(initialValue: edit)
        _hasDue = State(initialValue: edit.dueDay != nil)
    }

    private var lists: [TaskList] { service.lists[row.accountID] ?? [] }

    var body: some View {
        Form {
            Section {
                TextField(.ui("Title"), text: $edit.title)
                    .font(.headline)
                TextField(.ui("Notes"), text: $edit.notes, axis: .vertical)
                    .lineLimit(3...10)
            }

            Section {
                Toggle(.ui("Due date"), isOn: $hasDue.animation())
                if hasDue {
                    DatePicker(
                        .ui("Due"),
                        selection: Binding(
                            get: { edit.dueDay ?? Calendar.current.startOfDay(for: .now) },
                            set: { edit.dueDay = $0 }),
                        displayedComponents: .date)
                }
                if lists.count > 1 {
                    Picker(.ui("List"), selection: $edit.listID) {
                        ForEach(lists) { list in
                            Text(list.name).tag(Optional(list.id))
                        }
                    }
                }
            }

            if row.task.parentID == nil {
                Section {
                    ForEach(service.steps(of: row)) { step in
                        HStack {
                            Button {
                                Task {
                                    await service.setDone(
                                        step.isDone == false, accountID: row.accountID,
                                        taskID: step.id)
                                }
                            } label: {
                                Image(systemName: step.isDone ? "checkmark.circle.fill" : "circle")
                            }
                            .buttonStyle(.plain)
                            Text(step.title)
                                .strikethrough(step.isDone)
                        }
                        .swipeActions {
                            Button(.ui("Delete"), systemImage: "trash", role: .destructive) {
                                Task {
                                    await service.delete(accountID: row.accountID, taskID: step.id)
                                }
                            }
                        }
                    }
                    TextField(.ui("Add a step"), text: $newStep)
                        .submitLabel(.done)
                        .onSubmit {
                            let title = newStep
                            newStep = ""
                            Task {
                                await service.create(
                                    title: title, accountID: row.accountID,
                                    listID: row.task.taskListID, parentID: row.task.id)
                            }
                        }
                } header: {
                    Text(.ui("Steps"))
                }
            }

            Section {
                Button(.ui("Delete task"), role: .destructive) {
                    Task {
                        await service.delete(accountID: row.accountID, taskID: row.task.id)
                        dismiss()
                    }
                }
            }
        }
        .navigationTitle(Text(.ui("Task")))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(.ui("Cancel")) { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(.ui("Done")) {
                    var final = edit
                    if hasDue == false { final.dueDay = nil }
                    if hasDue, final.dueDay == nil {
                        final.dueDay = Calendar.current.startOfDay(for: .now)
                    }
                    Task {
                        await service.save(final, accountID: row.accountID, taskID: row.task.id)
                    }
                    dismiss()
                }
                .disabled(edit.title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }
}

#endif

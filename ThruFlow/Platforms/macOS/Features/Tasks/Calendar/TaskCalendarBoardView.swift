//
//  TaskCalendarBoardView.swift
//  ThruFlow
//
//

import SwiftUI

struct TaskMultiDayBoard: View {
    @Environment(\.calendar) private var calendar

    let dates: [Date]
    let selectedDate: Date
    let snapshot: TaskCalendarSnapshot
    let filter: TaskCalendarFilter
    let searchQuery: DatabaseSearchQuery
    let columnWidth: CGFloat
    var revealsRows = false
    var rowRevealDeadline: ContinuousClock.Instant?
    let onSelectDate: (Date) -> Void
    let onToggle: (Todo) -> Void
    let onEdit: (Todo) -> Void
    let onError: (String) -> Void
    let onMove: (Todo, Date) -> Void

    var body: some View {
        GeometryReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(dates, id: \.self) { date in
                        TaskDayColumn(
                            date: date,
                            isSelected: calendar.isDate(date, inSameDayAs: selectedDate),
                            todos: todosForDate(date),
                            width: columnWidth,
                            revealsRows: revealsRows && date == dates.first,
                            rowRevealDeadline: rowRevealDeadline,
                            onSelect: { onSelectDate(date) },
                            onToggle: onToggle,
                            onEdit: onEdit,
                            onError: onError,
                            onMove: { todoID in
                                guard let todo = snapshot.todo(id: todoID) else { return }
                                onMove(todo, date)
                            }
                        )
                        .frame(height: max(320, proxy.size.height - 16))
                    }
                }
                .padding(12)
            }
            .scrollIndicators(.visible)
        }
    }

    private func todosForDate(_ date: Date) -> [Todo] {
        snapshot.todos(on: date)
            .filter(filter.includes)
            .filter(searchQuery.matchesTask)
            .sorted(by: TaskBoardSort.areInIncreasingOrder)
    }
}

private struct TaskDayColumn: View {
    @Environment(\.locale) private var locale

    let date: Date
    let isSelected: Bool
    let todos: [Todo]
    let width: CGFloat
    let revealsRows: Bool
    let rowRevealDeadline: ContinuousClock.Instant?
    let onSelect: () -> Void
    let onToggle: (Todo) -> Void
    let onEdit: (Todo) -> Void
    let onError: (String) -> Void
    let onMove: (UUID) -> Void

    var body: some View {
        let groups = TaskBoardGroup.groups(for: todos)
        let revealIndices = Dictionary(uniqueKeysWithValues: groups.lazy.flatMap(\.todos).prefix(5).enumerated().map {
            ($0.element.id, $0.offset)
        })

        VStack(spacing: 0) {
            Button(action: onSelect) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(date.formatted(.dateTime.locale(locale).weekday(.wide)))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        Text(date.formatted(.dateTime.locale(locale).month().day()))
                            .font(.title3.weight(.semibold))

                        CalendarTaskIndicators(todos: todos, date: date)
                    }

                    Spacer(minLength: 0)

                    Text("\(todos.filter { !$0.isCompleted }.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if todos.isEmpty {
                        Text(String(localized: "タスクはありません"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 100)
                    } else {
                        ForEach(groups) { group in
                            TaskBoardGroupHeader(group: group)

                            ForEach(group.todos) { todo in
                                taskCard(todo)
                                    .featureRowReveal(
                                        index: revealIndices[todo.id] ?? 5,
                                        enabled: revealsRows,
                                        eligibleUntil: rowRevealDeadline
                                    )
                            }
                        }
                    }
                }
                .padding(10)
            }
        }
        .frame(width: width)
        .background(Color.primary.opacity(0.035))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(isSelected ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.08))
        }
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first,
                  let uuid = taskID(from: id) else {
                return false
            }
            onMove(uuid)
            return true
        }
    }

    @ViewBuilder
    private func taskCard(_ todo: Todo) -> some View {
        let card = TaskBoardCard(
            todo: todo,
            onToggle: { onToggle(todo) },
            onEdit: { onEdit(todo) },
            onError: onError
        )

        if canDrag(todo) {
            card.draggable("task:\(todo.id.uuidString)")
        } else {
            card
        }
    }

    private func canDrag(_ todo: Todo) -> Bool {
        guard !todo.isCompleted else { return false }
        guard todo.taskType == .habit else { return true }
        return HabitDefinition(todo: todo)?.goalSchedule == .weeklyCount
    }

    private func taskID(from payload: String) -> UUID? {
        guard payload.hasPrefix("task:") else { return nil }
        return UUID(uuidString: String(payload.dropFirst("task:".count)))
    }

}

struct TaskMonthGrid: View {
    @Environment(\.calendar) private var calendar

    let anchorDate: Date
    let dates: [Date]
    let selectedDate: Date
    let snapshot: TaskCalendarSnapshot
    let filter: TaskCalendarFilter
    let searchQuery: DatabaseSearchQuery
    let onSelectDate: (Date) -> Void
    let onEdit: (Todo) -> Void
    let onError: (String) -> Void
    let onMove: (Todo, Date) -> Bool

    private let columns = Array(repeating: GridItem(.flexible(minimum: 72), spacing: 6), count: 7)

    var body: some View {
        GeometryReader { geometry in
            ScrollView([.horizontal, .vertical]) {
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(weekdaySymbols, id: \.self) { symbol in
                        Text(symbol)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                    }

                    ForEach(dates, id: \.self) { date in
                        monthCell(date)
                    }
                }
                .padding(12)
                .frame(minWidth: geometry.size.width)
            }
        }
    }

    private func monthCell(_ date: Date) -> some View {
        let dayTodos = todosForDate(date)
        let isSelected = calendar.isDate(date, inSameDayAs: selectedDate)
        let isCurrentMonth = calendar.isDate(date, equalTo: anchorDate, toGranularity: .month)

        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Button {
                    onSelectDate(date)
                } label: {
                    Text(Self.dayFormatter.string(from: date))
                        .font(.caption.weight(isSelected ? .bold : .medium))
                        .foregroundStyle(isSelected ? Color.white : isCurrentMonth ? Color.primary : Color.secondary)
                        .frame(width: 24, height: 24)
                        .background(isSelected ? Color.accentColor : Color.clear)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)

                Spacer(minLength: 0)

                if !dayTodos.isEmpty {
                    Button { onSelectDate(date) } label: {
                        Text("\(dayTodos.filter(\.isCompleted).count)/\(dayTodos.count)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }

            ForEach(dayTodos.prefix(2)) { todo in
                let label = Button { onEdit(todo) } label: {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(todo.area.map { Color(hex: $0.colorHex) } ?? .secondary)
                            .frame(width: 5, height: 5)
                        Text(TodoDisplay.title(for: todo))
                            .lineLimit(1)
                    }
                    .font(.caption2)
                    .foregroundStyle(todo.isCompleted ? .secondary : .primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    MacTaskContextMenu(todo: todo, onEdit: { onEdit(todo) }, onError: onError)
                }

                if canDrag(todo) {
                    label.draggable("task:\(todo.id.uuidString)")
                } else {
                    label
                }
            }

            if !dayTodos.isEmpty {
                Button { onSelectDate(date) } label: {
                    if dayTodos.contains(where: { $0.taskType == .habit && !$0.isCompleted }) {
                        Label(String(localized: "習慣一覧"), systemImage: "exclamationmark.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(.red)
                    } else {
                        Text(String(localized: "残り \(dayTodos.filter { !$0.isCompleted }.count)"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 0)
        }
        .padding(8)
        .frame(maxWidth: .infinity, minHeight: 88, alignment: .topLeading)
        .background {
            Rectangle()
                .fill(isCurrentMonth ? Color.primary.opacity(0.04) : Color.primary.opacity(0.018))
                .contentShape(Rectangle())
                .onTapGesture { onSelectDate(date) }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(isSelected ? Color.accentColor.opacity(0.5) : Color.primary.opacity(0.07))
                .allowsHitTesting(false)
        }
        .opacity(isCurrentMonth ? 1 : 0.55)
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { payloads, _ in
            guard let payload = payloads.first,
                  payload.hasPrefix("task:"),
                  let id = UUID(uuidString: String(payload.dropFirst("task:".count))),
                  let todo = snapshot.todo(id: id) else { return false }
            return onMove(todo, date)
        }
    }

    private func todosForDate(_ date: Date) -> [Todo] {
        snapshot.todos(on: date)
            .filter(filter.includes)
            .filter(searchQuery.matchesTask)
            .sorted(by: TaskBoardSort.areInIncreasingOrder)
    }

    private func canDrag(_ todo: Todo) -> Bool {
        guard !todo.isCompleted else { return false }
        guard todo.taskType == .habit else { return true }
        return HabitDefinition(todo: todo)?.goalSchedule == .weeklyCount
    }

    private var weekdaySymbols: [String] {
        CalendarWeekdaySymbols.orderedAbbreviated(calendar: calendar)
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "d"
        return formatter
    }()
}

private struct TaskBoardCard: View {
    let todo: Todo
    let onToggle: () -> Void
    let onEdit: () -> Void
    let onError: (String) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Button(action: onToggle) {
                Image(systemName: todo.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(tint)
            }
            .buttonStyle(.plain)

            Button(action: onEdit) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(TodoDisplay.title(for: todo))
                        .font(titleIsPlaceholder ? .subheadline.weight(.medium).italic() : .subheadline.weight(.medium))
                        .foregroundStyle(titleIsPlaceholder ? Color.secondary.opacity(0.7) : Color.primary)
                        .strikethrough(todo.isCompleted)
                        .lineLimit(3)

                    HStack(spacing: 5) {
                        Text(verbatim: "\(todo.area?.symbolName ?? DefaultAreas.taskInboxSymbol) \(TodoDisplay.flowContextName(for: todo))")
                            .foregroundStyle(tint)

                        Spacer(minLength: 0)

                        if todo.measurement != .checkbox {
                            Text(summary)
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .opacity(todo.isCompleted ? 0.55 : 1)
        .contentShape(Rectangle())
        .contextMenu {
            MacTaskContextMenu(todo: todo, onEdit: onEdit, onError: onError)
        }
    }

    private var titleIsPlaceholder: Bool {
        todo.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var tint: Color {
        guard let area = todo.area, !DefaultAreas.isTaskInbox(area) else {
            return .secondary
        }
        return Color(hex: area.colorHex)
    }

    private var summary: String {
        TodoProgressCalculator().summary(
            measurement: todo.measurement,
            plannedAmount: todo.plannedAmount,
            actualProgress: todo.actualProgress,
            focusDurationSeconds: todo.focusDurationSeconds
        )
    }
}

private struct TaskBoardGroupHeader: View {
    let group: TaskBoardGroup

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(group.tint)
                .frame(width: 6, height: 6)
            Text(group.title)
                .font(.caption.weight(.semibold))
            Text("\(group.todos.count)")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
    }
}

private struct TaskBoardGroup: Identifiable {
    let type: AreaType
    let todos: [Todo]

    var id: String { type.rawValue }

    var title: String {
        type == .habit ? String(localized: "習慣一覧") : type.displayName
    }

    var tint: Color {
        switch type {
        case .habit: .red
        case .neutral: .blue
        case .nice: .green
        }
    }

    static func groups(for todos: [Todo]) -> [TaskBoardGroup] {
        let order: [AreaType] = [.habit, .neutral, .nice]
        return order.compactMap { type in
            let matching = todos.filter { $0.taskGroupType == type }
            return matching.isEmpty ? nil : TaskBoardGroup(type: type, todos: matching)
        }
    }
}

enum TaskBoardSort {
    nonisolated static func areInIncreasingOrder(_ lhs: Todo, _ rhs: Todo) -> Bool {
        if lhs.isCompleted != rhs.isCompleted {
            return !lhs.isCompleted
        }
        if lhs.sortIndex != rhs.sortIndex {
            return lhs.sortIndex < rhs.sortIndex
        }
        return lhs.createdAt < rhs.createdAt
    }
}

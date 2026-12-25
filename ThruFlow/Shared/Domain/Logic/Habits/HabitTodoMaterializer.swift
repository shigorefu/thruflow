//
//  HabitTodoMaterializer.swift
//  ThruFlow
//

import Foundation
import SwiftData

@MainActor
struct HabitTodoMaterializer {
    var calendar: Calendar = .current
    var dayBoundary: AppDayBoundary = .midnight

    @discardableResult
    func materialize(
        areas: [Area],
        dates: [Date],
        modelContext: ModelContext,
        now: Date = .now,
        knownTodos: [Todo]? = nil,
        knownTodosAreComplete: Bool = false,
        reconcilesDuplicates: Bool = true
    ) throws -> Bool {
        var todos: [Todo]
        if let knownTodos {
            todos = knownTodos
        } else {
            todos = try modelContext.fetch(FetchDescriptor<Todo>())
        }
        var changed = false

        // A complete collection can prove that duplicate repair has no work.
        // Supplied windows remain conservative; lightweight updates still repair
        // imported collisions even when no full reconciliation was requested.
        let hasCompleteTodos = knownTodos == nil || knownTodosAreComplete
        let today = dayBoundary.day(containing: now, calendar: calendar)
        let normalizedDates = uniqueDays(dates).sorted()
#if THRUFLOW_LOCAL_BETA
        if !hasCompleteTodos {
            // Flow queries a bounded window. A completed template may be older
            // than that window, and a sibling may already exist on disk.
            let extra = try supplementalTaskHabits(days: normalizedDates, today: today, in: modelContext)
            if !extra.isEmpty {
                let present = Set(todos.map(\.id))
                todos.append(contentsOf: extra.filter { !present.contains($0.id) })
            }
        }
#endif
        let needsConservativeReconciliation = reconcilesDuplicates && !hasCompleteTodos
        if needsConservativeReconciliation || HabitTodoReconciler(calendar: calendar).hasDuplicateOccurrences(in: todos) {
            let sessions = try modelContext.fetch(FetchDescriptor<FlowSession>())
            let segments = try modelContext.fetch(FetchDescriptor<FlowSegment>())
            let reconciliation = HabitTodoReconciler(calendar: calendar).reconcile(
                todos: todos,
                sessions: sessions,
                segments: segments,
                now: now
            )
            changed = reconciliation.changed

            if reconciliation.changed {
                try FlowProgressReconciler().reconcile(
                    todos: reconciliation.canonicalTodos.map(Optional.some),
                    areas: reconciliation.affectedAreas.map(Optional.some),
                    modelContext: modelContext,
                    now: now
                )
                todos = try modelContext.fetch(FetchDescriptor<Todo>())
            }
        }

        // Flow history and its derived Todo status may arrive separately.
        // Resolve measured weekly occurrences before deciding which one is
        // completed and counts toward the weekly quota.
        let measuredWeeklyTodos = todos.filter {
            !$0.isDeleted && !$0.isArchived && $0.measurement != .checkbox &&
                HabitDefinition(todo: $0)?.goalSchedule == .weeklyCount
        }
        if !measuredWeeklyTodos.isEmpty {
            let previous = measuredWeeklyTodos.map {
                (todo: $0, seconds: $0.recordedFocusSeconds,
                 progress: $0.actualProgress, status: $0.status)
            }
            try FlowProgressReconciler().reconcile(
                todos: measuredWeeklyTodos.map(Optional.some), areas: [],
                modelContext: modelContext, now: now
            )
            changed = changed || previous.contains {
                $0.todo.recordedFocusSeconds != $0.seconds ||
                    $0.todo.actualProgress != $0.progress || $0.todo.status != $0.status
            }
        }

        // A calendar may have generated future days before archiving, including
        // records received later from another device. The Area need not be in
        // the caller's active-area list for these unused occurrences to retire.
        let archivedChanged = ArchivedHabitTodoReconciler(
            calendar: calendar, dayBoundary: dayBoundary
        ).reconcile(todos: todos, now: now)
        changed = archivedChanged || changed

        var knownTodos = todos.filter { !$0.isDeleted && (!$0.isArchived || $0.isCompleted) }
        var nextSortIndex = (knownTodos.map(\.sortIndex).min() ?? 0) - 1
#if THRUFLOW_LOCAL_BETA
        if generateTaskHabits(
            from: knownTodos, days: normalizedDates, today: today, now: now,
            nextSortIndex: &nextSortIndex, in: modelContext
        ) { changed = true }
#endif
        let planner = RequiredTodoPlanner(calendar: calendar, dayBoundary: dayBoundary)
        let projects = try modelContext.fetch(FetchDescriptor<Project>())
        let activeHabits = (areas.map { HabitDefinition(area: $0) } +
            projects.compactMap { HabitDefinition(project: $0) }).filter(\.isActive)

        // A completion imported after calendar planning can make an unused
        // occurrence a rest day. Preserve all worked or history-bearing tasks.
        for todo in knownTodos where !todo.isCompleted && !todo.isArchived {
            guard let date = todo.scheduledDate, date >= today,
                  let habit = HabitDefinition(todo: todo), habit.isActive,
                  todo.actualProgress == 0 && todo.recordedFocusSeconds == 0,
                  (todo.flowSessions?.isEmpty ?? true) && (todo.flowSegments?.isEmpty ?? true),
                  planner.isRestDay(for: habit, in: knownTodos, on: date) else { continue }
            todo.softDelete(now: now)
            changed = true
        }

        for date in normalizedDates {
            for area in activeHabits {
                if area.goalSchedule == .weeklyCount &&
                    !calendar.isDate(date, inSameDayAs: today) {
                    continue
                }

                guard let todo = planner.makeRequiredTodo(
                    for: area,
                    existingTodos: knownTodos,
                    on: date,
                    sortIndex: nextSortIndex
                ) else {
                    continue
                }

                modelContext.insert(todo)
                knownTodos.append(todo)
                nextSortIndex -= 1
                changed = true
            }
        }

        if changed {
            try modelContext.save()
        }
        return changed
    }

#if THRUFLOW_LOCAL_BETA
    /// Fetch roots even when old or completed. Child rows have a distinct
    /// prefix so a one-day dashboard never needs the entire recurrence history.
    func supplementalTaskHabits(days: [Date], today: Date, in context: ModelContext) throws -> [Todo] {
        guard let start = days.first(where: { $0 >= today }), let last = days.last,
              let end = calendar.date(byAdding: .day, value: 1, to: last) else { return [] }
        let missing = Date.distantPast
        let descriptor = FetchDescriptor<Todo>(predicate: #Predicate { todo in
            todo.deletedAt == nil && todo.archivedAt == nil && (
                todo.habitOwnerKeyRawValue?.contains("task:") == true ||
                (todo.habitOwnerKeyRawValue?.contains("daily:") == true &&
                    (todo.scheduledDate ?? missing) >= start && (todo.scheduledDate ?? missing) < end)
            )
        })
        return try context.fetch(descriptor)
    }

    private func generateTaskHabits(
        from todos: [Todo], days: [Date], today: Date, now: Date,
        nextSortIndex: inout Int, in context: ModelContext
    ) -> Bool {
        guard days.contains(where: { $0 >= today }) else { return false }
        var occupied: [UUID: Set<Date>] = [:]
        var templates: [Todo] = []
        for todo in todos {
            guard let owner = todo.taskHabitOwnerID, let day = todo.scheduledDate else { continue }
            occupied[owner, default: []].insert(calendar.startOfDay(for: day))
            if todo.isTaskHabitTemplate && !todo.isDeleted && !todo.isArchived { templates.append(todo) }
        }
        var changed = false
        for template in templates {
            guard let area = template.area, !area.isArchived, template.project?.isCompleted != true,
                  let first = template.scheduledDate else { continue }
            let earliest = max(today, calendar.startOfDay(for: first))
            for day in days where day >= earliest {
                guard occupied[template.id, default: []].insert(day).inserted else { continue }
                let next = Todo(
                    title: template.title, notes: template.notes, hashtags: template.hashtags,
                    area: area, project: template.project, habitOccurrence: true,
                    measurement: template.measurement, priority: template.priority,
                    plannedAmount: template.plannedAmount, scheduledDate: day,
                    scheduledTimeMinutes: template.scheduledTimeMinutes, reminderEnabled: template.reminderEnabled,
                    sortIndex: nextSortIndex, createdAt: now, updatedAt: now
                )
                next.habitOwnerKeyRawValue = "daily:\(template.id)"
                context.insert(next)
                nextSortIndex -= 1
                changed = true
            }
        }
        return changed
    }
#endif

    private func uniqueDays(_ dates: [Date]) -> [Date] {
        var seen = Set<Date>()
        return dates
            .map(calendar.startOfDay(for:))
            .filter { seen.insert($0).inserted }
    }
}

import Foundation
import SwiftData

nonisolated struct OrphanTodoReconciliationResult: Equatable {
    let reconnectedFromHistoryCount: Int
    let reconnectedFromHabitTemplateCount: Int
    let reconciledHabitDuplicates: Bool

    var changed: Bool {
        reconnectedFromHistoryCount > 0 || reconnectedFromHabitTemplateCount > 0 || reconciledHabitDuplicates
    }
}

nonisolated struct OrphanTodoReconciler {
    var calendar: Calendar = .current

    @discardableResult
    func reconcile(
        modelContext: ModelContext,
        now: Date = .now
    ) throws -> OrphanTodoReconciliationResult {
        let todos = try modelContext.fetch(FetchDescriptor<Todo>())
        let orphanTodos = todos.filter { !$0.isDeleted && $0.area == nil }
        let habitReconciler = HabitTodoReconciler(calendar: calendar)
        guard !orphanTodos.isEmpty || habitReconciler.hasDuplicateOccurrences(in: todos) else {
            return OrphanTodoReconciliationResult(
                reconnectedFromHistoryCount: 0, reconnectedFromHabitTemplateCount: 0,
                reconciledHabitDuplicates: false
            )
        }
        let areas: [Area]
        if orphanTodos.isEmpty { areas = [] }
        else { areas = try modelContext.fetch(FetchDescriptor<Area>()) }
        let orphanIDs = Set(orphanTodos.map(\.id))
        let historyAreas = try historyAreaIndex(orphanIDs: orphanIDs, modelContext: modelContext)
        let planner = RequiredTodoPlanner(calendar: calendar)

        var historyCount = 0
        var templateCount = 0

        for todo in orphanTodos {
            if case .unique(let area)? = historyAreas[todo.id] {
                todo.area = area
                todo.updatedAt = now
                historyCount += 1
                continue
            }

            let candidates = areas.filter { area in
                guard planner.matchesGeneratedTemplate(todo, for: area),
                      let scheduledDate = todo.scheduledDate else {
                    return false
                }

                return planner.existingRequiredTodo(
                    for: area,
                    in: todos,
                    on: scheduledDate
                ) == nil
            }

            guard candidates.count == 1, let area = candidates.first else {
                continue
            }

            todo.area = area
            todo.updatedAt = now
            templateCount += 1
        }

        // Reattachment can introduce an occurrence collision that was absent
        // from the original full collection's identity check.
        var reconciledHabitDuplicates = false
        if habitReconciler.hasDuplicateOccurrences(in: todos) {
            // Canonical Habit preference depends on all occurrence history. Only
            // an actual collision, including one introduced above, needs it.
            let sessions = try modelContext.fetch(FetchDescriptor<FlowSession>())
            let segments = try modelContext.fetch(FetchDescriptor<FlowSegment>())
            let habitReconciliation = habitReconciler.reconcile(
                todos: todos, sessions: sessions, segments: segments, now: now
            )
            reconciledHabitDuplicates = habitReconciliation.changed
            if habitReconciliation.changed {
                try FlowProgressReconciler().reconcile(
                    todos: habitReconciliation.canonicalTodos.map(Optional.some),
                    areas: habitReconciliation.affectedAreas.map(Optional.some),
                    modelContext: modelContext,
                    now: now
                )
            }
        }

        let result = OrphanTodoReconciliationResult(
            reconnectedFromHistoryCount: historyCount,
            reconnectedFromHabitTemplateCount: templateCount,
            reconciledHabitDuplicates: reconciledHabitDuplicates
        )
        guard result.changed else { return result }

        try modelContext.save()
        return result
    }

    private enum HistoryArea {
        case unique(Area)
        case conflicting
    }

    /// Build only requested orphan entries; a second distinct Area stays
    /// conflicting even if later history repeats the first Area.
    private func historyAreaIndex(
        orphanIDs: Set<UUID>, modelContext: ModelContext
    ) throws -> [UUID: HistoryArea] {
        guard !orphanIDs.isEmpty else { return [:] }
        var result: [UUID: HistoryArea] = [:]
        func include(todoID: UUID, area: Area?) {
            guard let area else { return }
            if let existing = result[todoID] {
                switch existing {
                case .unique(let previous) where previous.id != area.id:
                    result[todoID] = .conflicting
                default:
                    break
                }
            } else {
                result[todoID] = .unique(area)
            }
        }
        let identifiers = Array(orphanIDs)
        let batchSize = 32
        for offset in stride(from: 0, to: identifiers.count, by: batchSize) {
            let batch = Array(identifiers[offset..<min(offset + batchSize, identifiers.count)])
            let sessions = try modelContext.fetch(FetchDescriptor<FlowSession>(predicate: #Predicate {
                $0.todo.flatMap { batch.contains($0.id) } ?? false
            }))
            for session in sessions {
                guard let id = session.todo?.id else { continue }
                include(todoID: id, area: session.area)
            }
            let segments = try modelContext.fetch(FetchDescriptor<FlowSegment>(predicate: #Predicate {
                $0.todo.flatMap { batch.contains($0.id) } ?? false
            }))
            for segment in segments {
                guard let id = segment.todo?.id else { continue }
                include(todoID: id, area: segment.area)
            }
        }
        return result
    }
}

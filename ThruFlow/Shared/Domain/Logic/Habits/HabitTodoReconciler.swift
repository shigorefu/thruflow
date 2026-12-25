//
//  HabitTodoReconciler.swift
//  ThruFlow
//

import Foundation

nonisolated struct HabitTodoReconciliationResult {
    let changed: Bool
    let canonicalTodos: [Todo]
    let affectedAreas: [Area]
}

nonisolated struct HabitTodoReconciler {
    var calendar: Calendar = .current

    // Checking identities is cheap; load history only when a collision exists.
    func hasDuplicateOccurrences(in todos: [Todo]) -> Bool {
        var seen = Set<String>()
        return todos.contains { todo in
            guard isCandidate(todo) else { return false }
            return !seen.insert(occurrenceKey(todo)).inserted
        }
    }

    private func isCandidate(_ todo: Todo) -> Bool {
        (HabitDefinition(todo: todo) != nil || todo.taskHabitOwnerID != nil) && todo.externalTaskLinkRawValue == nil &&
            !todo.isArchived && !todo.isDeleted && todo.scheduledDate != nil
    }

    func reconcile(
        todos: [Todo],
        sessions: [FlowSession],
        segments: [FlowSegment],
        now: Date = .now
    ) -> HabitTodoReconciliationResult {
        let candidates = todos.filter(isCandidate)
        let groups = Dictionary(grouping: candidates, by: occurrenceKey)

        var canonicalTodos: [Todo] = []
        var affectedAreas: [Area] = []
        var changed = false

        for group in groups.values where group.count > 1 {
            let canonical = group.sorted {
                isPreferred($0, over: $1, sessions: sessions, segments: segments)
            }[0]
            let duplicates = group.filter { $0.id != canonical.id }

            merge(duplicates, into: canonical, sessions: sessions, segments: segments, now: now)
            canonicalTodos.append(canonical)
            if let area = canonical.area {
                affectedAreas.append(area)
            }
            changed = true
        }

        return HabitTodoReconciliationResult(
            changed: changed,
            canonicalTodos: unique(canonicalTodos),
            affectedAreas: unique(affectedAreas)
        )
    }

    private func occurrenceKey(_ todo: Todo) -> String {
        let ownerKey = todo.taskHabitOwnerID.map { "task:\($0)" } ?? HabitDefinition(todo: todo)?.ownerKey ?? ""
        let day = calendar.startOfDay(for: todo.scheduledDate ?? .distantPast)
        return "\(ownerKey)|\(day.timeIntervalSinceReferenceDate)"
    }

    private func isPreferred(
        _ lhs: Todo,
        over rhs: Todo,
        sessions: [FlowSession],
        segments: [FlowSegment]
    ) -> Bool {
        // A task template carries the recurrence identity. Keep it as the
        // canonical row even when an imported duplicate has more history.
        if lhs.isTaskHabitTemplate != rhs.isTaskHabitTemplate { return lhs.isTaskHabitTemplate }
        let lhsHistoryCount = historyCount(for: lhs, sessions: sessions, segments: segments)
        let rhsHistoryCount = historyCount(for: rhs, sessions: sessions, segments: segments)
        if lhsHistoryCount != rhsHistoryCount {
            return lhsHistoryCount > rhsHistoryCount
        }
        if lhs.isCompleted != rhs.isCompleted {
            return lhs.isCompleted
        }
        let lhsHasTitle = !lhs.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let rhsHasTitle = !rhs.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if lhsHasTitle != rhsHasTitle {
            return lhsHasTitle
        }
        if lhs.createdAt != rhs.createdAt {
            return lhs.createdAt < rhs.createdAt
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private func historyCount(
        for todo: Todo,
        sessions: [FlowSession],
        segments: [FlowSegment]
    ) -> Int {
        sessions.filter { $0.todo?.id == todo.id }.count +
            segments.filter { $0.todo?.id == todo.id }.count
    }

    private func merge(
        _ duplicates: [Todo],
        into canonical: Todo,
        sessions: [FlowSession],
        segments: [FlowSegment],
        now: Date
    ) {
        let allTodos = [canonical] + duplicates
        TaskTimingReconciler().merge(todos: allTodos, into: canonical)
        let completedAt = allTodos.compactMap(\.completedAt).min()
        let bestTitle = allTodos
            .map(\.title)
            .first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let bestNotes = allTodos.compactMap(\.notes).first
        let hashtags = allTodos.flatMap(\.hashtags)
        let maximumProgress = allTodos.map(\.actualProgress).max() ?? 0
        let maximumFocusSeconds = allTodos.map(\.recordedFocusSeconds).max() ?? 0

        if canonical.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            canonical.title = bestTitle ?? ""
        }
        if canonical.notes == nil {
            canonical.notes = bestNotes
        }
        canonical.hashtags = hashtags
        canonical.actualProgress = maximumProgress
        canonical.recordedFocusSeconds = maximumFocusSeconds
        canonical.sortIndex = allTodos.map(\.sortIndex).min() ?? canonical.sortIndex
        canonical.createdAt = allTodos.map(\.createdAt).min() ?? canonical.createdAt
        canonical.scheduledDate = canonical.scheduledDate.map(calendar.startOfDay(for:))

        if canonical.measurement == .checkbox, completedAt != nil {
            canonical.setCompleted(true, now: completedAt ?? now)
        } else if canonical.measurement != .checkbox {
            canonical.setProgress(maximumProgress, now: now)
        }

        let duplicateIDs = Set(duplicates.map(\.id))
        for session in sessions where session.todo.map({ duplicateIDs.contains($0.id) }) == true {
            session.todo = canonical
            session.updatedAt = now
        }
        for segment in segments where segment.todo.map({ duplicateIDs.contains($0.id) }) == true {
            segment.todo = canonical
        }
        for duplicate in duplicates {
            duplicate.softDelete(now: now)
        }
        canonical.updatedAt = now
    }

    private func unique<Model: AnyObject & Identifiable>(_ models: [Model]) -> [Model] where Model.ID == UUID {
        var seen = Set<UUID>()
        return models.filter { seen.insert($0.id).inserted }
    }
}

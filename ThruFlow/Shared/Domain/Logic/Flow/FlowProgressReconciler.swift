//
//  FlowProgressReconciler.swift
//  ThruFlow
//

import Foundation
import SwiftData

struct FlowProgressReconciler {
    nonisolated init() {}

    nonisolated func reconcileAll(modelContext: ModelContext, now: Date = .now) throws {
        let todos = try modelContext.fetch(FetchDescriptor<Todo>())
        let areas = try modelContext.fetch(FetchDescriptor<Area>())
        try reconcile(
            todos: todos,
            areas: areas,
            modelContext: modelContext,
            now: now
        )
    }

    nonisolated func reconcile(
        session: FlowSession,
        modelContext: ModelContext,
        excludingSessionIDs: Set<UUID> = [],
        excludingSegmentIDs: Set<UUID> = [],
        now: Date = .now
    ) throws {
        try reconcile(
            todos: [session.todo] + session.resolvedSegments.map(\.todo),
            areas: [session.area] + session.resolvedSegments.map(\.area),
            modelContext: modelContext,
            excludingSessionIDs: excludingSessionIDs,
            excludingSegmentIDs: excludingSegmentIDs,
            now: now
        )
    }

    nonisolated func reconcile(
        todos: [Todo?],
        areas: [Area?],
        modelContext: ModelContext,
        excludingSessionIDs: Set<UUID> = [],
        excludingSegmentIDs: Set<UUID> = [],
        now: Date = .now
    ) throws {
        let measuredTodos = unique(todos.compactMap { $0 }).filter { $0.measurement != .checkbox }
        let uniqueAreas = unique(areas.compactMap { $0 })
        guard !measuredTodos.isEmpty || !uniqueAreas.isEmpty else { return }
        var todoSeconds = Dictionary(uniqueKeysWithValues: measuredTodos.map { ($0.id, 0) })
        var areaSeconds = Dictionary(uniqueKeysWithValues: uniqueAreas.map { ($0.id, 0) })

        // Keep the two owners independent: a segment can credit a different
        // Area from its Task's current Area. Only requested IDs have an entry.
        let sessions = try modelContext.fetch(FetchDescriptor<FlowSession>())
        for session in sessions where !excludingSessionIDs.contains(session.id) && contributesToProgress(session) {
            let segments = session.resolvedSegments
            if segments.isEmpty {
                let seconds = session.resolvedActualFocusDurationSeconds
                if !todoSeconds.isEmpty, let id = session.todo?.id { todoSeconds[id]? += seconds }
                if !areaSeconds.isEmpty, let id = session.area?.id { areaSeconds[id]? += seconds }
            } else {
                for segment in segments where !excludingSegmentIDs.contains(segment.id) {
                    let seconds = segment.resolvedFocusSeconds
                    if !todoSeconds.isEmpty, let id = segment.todo?.id { todoSeconds[id]? += seconds }
                    if !areaSeconds.isEmpty, let id = segment.area?.id { areaSeconds[id]? += seconds }
                }
            }
        }

        for todo in measuredTodos {
            let seconds = todoSeconds[todo.id, default: 0]
            let progress = todo.measurement == .focusBlocks
                ? BlockUnit.wholeBlocks(forFocusedSeconds: seconds)
                : seconds / 60
            let status = TodoProgressCalculator().status(
                measurement: todo.measurement,
                plannedAmount: todo.plannedAmount,
                actualProgress: progress
            )
            // Planning can reconcile repeatedly; unchanged derived values must
            // not produce new writes or trigger another materialization pass.
            if todo.recordedFocusSeconds != seconds ||
                todo.actualProgress != progress || todo.status != status {
                todo.recordedFocusSeconds = seconds
                todo.setProgress(progress, now: now)
            }
        }

        for area in uniqueAreas {
            let seconds = areaSeconds[area.id, default: 0]
            guard area.recordedFocusSeconds != seconds else { continue }
            area.recordedFocusSeconds = seconds
            area.updatedAt = now
        }
    }

    nonisolated private func contributesToProgress(_ session: FlowSession) -> Bool {
        switch session.status {
        case .breakTime, .awaitingResult, .completed:
            true
        case .active, .paused, .interrupted:
            false
        }
    }

    nonisolated private func unique<Model: AnyObject & Identifiable>(_ models: [Model]) -> [Model] where Model.ID == UUID {
        var seen = Set<UUID>()
        return models.filter { seen.insert($0.id).inserted }
    }
}

import Foundation
import SwiftData

@ModelActor
actor ProductWidgetProjectionActor {
    nonisolated static func tasks(
        container: ModelContainer, now: Date, calendar: Calendar, dayBoundary: AppDayBoundary
    ) async throws -> TasksWidgetSnapshot {
        let task = Task.detached(priority: .utility) {
            let reader = ProductWidgetProjectionActor(modelContainer: container)
            return try await reader.tasksSnapshot(now: now, calendar: calendar, dayBoundary: dayBoundary)
        }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    nonisolated static func dots(
        container: ModelContainer, now: Date, calendar: Calendar, dayBoundary: AppDayBoundary
    ) async throws -> DotsWidgetSnapshot {
        let task = Task.detached(priority: .utility) {
            let reader = ProductWidgetProjectionActor(modelContainer: container)
            return try await reader.dotsSnapshot(now: now, calendar: calendar, dayBoundary: dayBoundary)
        }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    private func tasksSnapshot(now: Date, calendar: Calendar, dayBoundary: AppDayBoundary) throws -> TasksWidgetSnapshot {
        try Task.checkCancellation()
        // Scheduled dates are calendar dates, rather than shifted Flow instants.
        let today = dayBoundary.day(containing: now, calendar: calendar)
        let start = calendar.startOfDay(for: today)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        let missingDate = Date.distantPast
        let todos = try modelContext.fetch(FetchDescriptor<Todo>(predicate: #Predicate {
            ($0.scheduledDate ?? missingDate) >= start && ($0.scheduledDate ?? missingDate) < end
        }, sortBy: [SortDescriptor(\Todo.updatedAt)]))
        try Task.checkCancellation()
        return ProductWidgetSnapshotBuilder(calendar: calendar, dayBoundary: dayBoundary)
            .tasksSnapshot(todos: todos, now: now)
    }

    private func dotsSnapshot(now: Date, calendar: Calendar, dayBoundary: AppDayBoundary) throws -> DotsWidgetSnapshot {
        try Task.checkCancellation()
        let today = dayBoundary.day(containing: now, calendar: calendar)
        let first = calendar.date(byAdding: .day, value: -179, to: today) ?? today
        let start = dayBoundary.interval(for: first, calendar: calendar).start
        let end = dayBoundary.interval(for: today, calendar: calendar).end
        // Select by each contribution's own timestamp, including multi-day
        // parents with old or imprecise imported start/end timestamps.
        let segments = try modelContext.fetch(FetchDescriptor<FlowSegment>(predicate: #Predicate {
            $0.startedAt >= start && $0.startedAt < end
        }))
        var records: [StatisticsFlowRecord] = []
        for segment in segments {
            try Task.checkCancellation()
            guard let session = segment.session, session.status != .interrupted,
                  segment.resolvedFocusSeconds > 0 else { continue }
            records.append(StatisticsFlowRecord(
                sessionID: session.id, startedAt: segment.startedAt, areaID: segment.area?.id,
                areaColorHex: segment.area?.colorHex, focusSeconds: segment.resolvedFocusSeconds
            ))
        }
        let sessions = try modelContext.fetch(FetchDescriptor<FlowSession>(predicate: #Predicate {
            $0.startedAt >= start && $0.startedAt < end
        }))
        for session in sessions {
            try Task.checkCancellation()
            guard session.status != .interrupted, session.resolvedSegments.isEmpty,
                  session.resolvedActualFocusDurationSeconds > 0 else { continue }
            records.append(StatisticsFlowRecord(
                sessionID: session.id, startedAt: session.startedAt, areaID: session.area?.id,
                areaColorHex: session.area?.colorHex, focusSeconds: session.resolvedActualFocusDurationSeconds
            ))
        }
        try Task.checkCancellation()
        let projection = StatisticsHeatmapBuilder(calendar: calendar, dayBoundary: dayBoundary)
            .build(records: records, filter: StatisticsFilter(range: .days180), now: now)
        return ProductWidgetSnapshotBuilder(calendar: calendar, dayBoundary: dayBoundary)
            .dotsSnapshot(projection: projection, now: now)
    }
}

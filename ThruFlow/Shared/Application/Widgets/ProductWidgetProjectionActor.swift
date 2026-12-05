import Foundation
import os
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
        try await loadDots(container: container, now: now, calendar: calendar, dayBoundary: dayBoundary).snapshot
    }

    /// A nil day set is the one launch read; incremental requests fetch only exact dirty days.
    nonisolated static func loadDots(
        container: ModelContainer, now: Date, calendar: Calendar, dayBoundary: AppDayBoundary,
        days: Set<Date>? = nil
    ) async throws -> DotsWidgetProjection {
        let task = Task.detached(priority: .background) {
            let reader = ProductWidgetProjectionActor(modelContainer: container)
            return try await reader.dotsSnapshot(now: now, calendar: calendar, dayBoundary: dayBoundary, days: days)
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

    private func dotsSnapshot(
        now: Date, calendar: Calendar, dayBoundary: AppDayBoundary, days: Set<Date>?
    ) throws -> DotsWidgetProjection {
        let signposter = FlowPerformanceSignposts.signposter
        let interval = days == nil
            ? signposter.beginInterval("DotsFullProjection")
            : signposter.beginInterval("DotsIncrementalProjection")
        defer {
            if days == nil { signposter.endInterval("DotsFullProjection", interval) }
            else { signposter.endInterval("DotsIncrementalProjection", interval) }
        }
        try Task.checkCancellation()
        let today = dayBoundary.day(containing: now, calendar: calendar)
        let first = calendar.date(byAdding: .day, value: -179, to: today) ?? today
        let ranges: [DateInterval]
        if let days {
            ranges = days.sorted().map { dayBoundary.interval(for: $0, calendar: calendar) }
        } else {
            ranges = [DateInterval(start: dayBoundary.interval(for: first, calendar: calendar).start,
                                   end: dayBoundary.interval(for: today, calendar: calendar).end)]
        }
        var records: [StatisticsFlowRecord] = []
        var contributionDays: [String: Set<Date>] = [:]
        for range in ranges {
            try Task.checkCancellation()
            let start = range.start
            let end = range.end
            // Contribution timestamps, not parent timestamps, select older parents correctly.
            let segments = try modelContext.fetch(FetchDescriptor<FlowSegment>(predicate: #Predicate {
                $0.startedAt >= start && $0.startedAt < end
            }))
            for segment in segments {
                try Task.checkCancellation()
                guard let session = segment.session, session.status != .interrupted,
                      segment.resolvedFocusSeconds > 0 else { continue }
                let day = dayBoundary.day(containing: segment.startedAt, calendar: calendar)
                contributionDays["segment:\(segment.id)", default: []].insert(day)
                contributionDays["session:\(session.id)", default: []].insert(day)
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
                contributionDays["session:\(session.id)", default: []].insert(
                    dayBoundary.day(containing: session.startedAt, calendar: calendar))
                records.append(StatisticsFlowRecord(
                    sessionID: session.id, startedAt: session.startedAt, areaID: session.area?.id,
                    areaColorHex: session.area?.colorHex, focusSeconds: session.resolvedActualFocusDurationSeconds
                ))
            }
        }
        try Task.checkCancellation()
        let builder = StatisticsHeatmapBuilder(calendar: calendar, dayBoundary: dayBoundary)
        let snapshot: DotsWidgetSnapshot
        if let days {
            let grouped = Dictionary(grouping: records) { dayBoundary.day(containing: $0.startedAt, calendar: calendar) }
            snapshot = DotsWidgetSnapshot(generatedAt: now, days: days.sorted().map { date in
                let day = builder.makeDay(date: date, contributions: grouped[date] ?? [])
                return DotsWidgetDaySnapshot(date: day.date, focusedSeconds: day.totalFocusSeconds,
                    mixedColorHex: day.mixedColorHex)
            })
        } else {
            let projection = builder.build(records: records, filter: StatisticsFilter(range: .days180), now: now)
            snapshot = ProductWidgetSnapshotBuilder(calendar: calendar, dayBoundary: dayBoundary)
                .dotsSnapshot(projection: projection, now: now)
        }
        return DotsWidgetProjection(snapshot: snapshot, contributionDays: contributionDays)
    }
}

nonisolated struct DotsWidgetProjection: Sendable {
    let snapshot: DotsWidgetSnapshot
    let contributionDays: [String: Set<Date>]
}

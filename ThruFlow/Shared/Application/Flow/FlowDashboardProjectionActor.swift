import Foundation
import SwiftData

@ModelActor
actor FlowDashboardProjectionActor {
    nonisolated static func loadInput(
        modelContainer: ModelContainer, date: Date, calendar: Calendar, dayBoundary: AppDayBoundary
    ) async throws -> FlowDashboardInput {
        try await Task.detached(priority: .utility) {
            let reader = FlowDashboardProjectionActor(modelContainer: modelContainer)
            return try await reader.input(date: date, calendar: calendar, dayBoundary: dayBoundary)
        }.value
    }

    nonisolated static func project(
        input: FlowDashboardInput, date: Date, calendar: Calendar, dayBoundary: AppDayBoundary,
        activeSessionID: UUID?, activeFocusSeconds: Int, visualIdentityID: UUID?
    ) async -> FlowDashboardProjection {
        await Task.detached(priority: .utility) {
            input.project(date: date, calendar: calendar, dayBoundary: dayBoundary,
                          activeSessionID: activeSessionID, activeFocusSeconds: activeFocusSeconds,
                          visualIdentityID: visualIdentityID)
        }.value
    }

    /// The background context owns every loaded model; only value records leave it.
    func input(date: Date, calendar: Calendar, dayBoundary: AppDayBoundary) throws -> FlowDashboardInput {
        let day = dayBoundary.day(containing: date, calendar: calendar)
        let interval = dayBoundary.interval(for: day, calendar: calendar)
        let start = interval.start
        let end = interval.end
        let sessions = try modelContext.fetch(FetchDescriptor<FlowSession>(predicate: #Predicate {
            $0.startedAt >= start && $0.startedAt < end
        }))
        let breaks = try modelContext.fetch(FetchDescriptor<FlowBreak>(predicate: #Predicate {
            $0.startedAt >= start && $0.startedAt < end && $0.deletedAt == nil
        }))
        return Self.capture(sessions: sessions, breaks: breaks)
    }

    nonisolated static func capture(sessions: [FlowSession], breaks: [FlowBreak]) -> FlowDashboardInput {
        FlowDashboardInput(sessions: sessions.map { session in
            let seriesID = session.seriesID ?? session.id
            let elapsed = max(0, Int((session.endedAt ?? session.startedAt).timeIntervalSince(session.startedAt)))
            return FlowDashboardInput.Session(
                id: session.id, startedAt: session.startedAt, endedAt: session.endedAt,
                isInterrupted: session.statusRawValue == FlowSessionStatus.interrupted.rawValue,
                focusSeconds: session.actualFocusDurationSeconds ?? (session.endedAt == nil ? 0 : min(session.plannedFocusDurationSeconds,
                    max(0, elapsed - session.accumulatedPauseDurationSeconds))),
                context: context(area: session.direction, todo: session.todo, seriesID: seriesID),
                segments: (session.segments ?? []).map { segment in
                    FlowDashboardInput.Segment(
                        id: segment.id, startedAt: segment.startedAt, endedAt: segment.endedAt,
                        startFocusSeconds: segment.startFocusSeconds, endFocusSeconds: segment.endFocusSeconds,
                        context: context(area: segment.direction, todo: segment.todo, seriesID: seriesID)
                    )
                }
            )
        }, breaks: breaks.map {
            FlowDashboardInput.Break(
                id: $0.id, seriesID: $0.seriesID, previousSessionID: $0.previousSessionID,
                startedAt: $0.startedAt, adjustedEndAt: $0.adjustedEndAt,
                connectedUntil: $0.connectedUntil, timerStoppedAt: $0.timerStoppedAt,
                plannedDurationSeconds: $0.plannedDurationSeconds, isLongBreak: $0.isLongBreak,
                deletedAt: $0.deletedAt
            )
        })
    }

    nonisolated private static func context(area: Area?, todo: Todo?, seriesID: UUID) -> FlowDashboardInput.Context {
        let areaName = area?.name ?? String(localized: "その他")
        let title: String
        if let todo {
            let trimmed = todo.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let taskArea = todo.direction?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            title = !trimmed.isEmpty ? trimmed : (!taskArea.isEmpty ? "(\(taskArea))" : String(localized: "(その他)"))
        } else {
            title = "(\(areaName))"
        }
        return FlowDashboardInput.Context(
            seriesID: seriesID, taskID: todo?.id, areaID: area?.id, areaName: areaName,
            colorHex: area?.colorHex ?? "#8E8E93", symbol: area?.symbolName ?? "📥", taskTitle: title
        )
    }
}

extension FlowDashboardProjection {
    /// Reattach only model references required by native editors. Calculations have
    /// already completed off the UI actor. A stale projection never drops records.
    @MainActor func materialize(sessions: [FlowSession], breaks storedBreaks: [FlowBreak]) -> FlowDashboardSnapshot? {
        let sessionMap = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let segmentMap = Dictionary(sessions.flatMap { $0.segments ?? [] }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let breakMap = Dictionary(storedBreaks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var resolvedSegments: [FlowDashboardSegment] = []
        for value in segments {
            guard let session = sessionMap[value.sessionID] else { return nil }
            let segment = value.storedSegmentID.flatMap { segmentMap[$0] }
            guard value.storedSegmentID == nil || segment != nil else { return nil }
            resolvedSegments.append(FlowDashboardSegment(
                id: value.id, session: session, seriesID: value.seriesID, storedSegment: segment,
                startedAt: value.startedAt, endedAt: value.endedAt,
                startFraction: value.startFraction, endFraction: value.endFraction,
                focusSeconds: value.focusSeconds, taskID: value.taskID, areaID: value.areaID,
                areaName: value.areaName, colorHex: value.colorHex, symbol: value.symbol,
                taskTitle: value.taskTitle, isActive: value.isActive
            ))
        }
        var resolvedBreaks: [FlowDashboardBreak] = []
        for value in breaks {
            guard let stored = breakMap[value.storedBreakID] else { return nil }
            resolvedBreaks.append(FlowDashboardBreak(
                id: value.id, storedBreak: stored, seriesID: value.seriesID,
                startedAt: value.startedAt, endedAt: value.endedAt,
                plannedDurationSeconds: value.plannedDurationSeconds,
                isLongBreak: value.isLongBreak, isActive: value.isActive
            ))
        }
        return FlowDashboardSnapshot(
            date: date, totalFocusSeconds: totalFocusSeconds, flowCount: flowCount,
            segments: resolvedSegments, breaks: resolvedBreaks, seriesSpans: seriesSpans,
            palette: palette, paletteWeights: paletteWeights, dailyVisualSeed: dailyVisualSeed
        )
    }
}

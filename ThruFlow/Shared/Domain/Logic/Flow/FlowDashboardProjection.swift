import Foundation

/// Immutable input shared by background store reads and pure live projections.
/// No SwiftData model or context leaves its owning actor.
nonisolated struct FlowDashboardInput: Sendable {
    struct Context: Sendable {
        let seriesID: UUID
        let taskID: UUID?
        let areaID: UUID?
        let areaName: String
        let colorHex: String
        let symbol: String
        let taskTitle: String
    }
    struct Session: Sendable {
        let id: UUID
        let startedAt: Date
        let endedAt: Date?
        let isInterrupted: Bool
        let focusSeconds: Int
        let context: Context
        let segments: [Segment]
    }
    struct Segment: Sendable {
        let id: UUID
        let startedAt: Date
        let endedAt: Date?
        let startFocusSeconds: Int
        let endFocusSeconds: Int?
        let context: Context
    }
    struct Break: Sendable {
        let id: UUID
        let seriesID: UUID
        let previousSessionID: UUID
        let startedAt: Date
        let adjustedEndAt: Date?
        let connectedUntil: Date?
        let timerStoppedAt: Date?
        let plannedDurationSeconds: Int
        let isLongBreak: Bool
        let deletedAt: Date?
    }
    let sessions: [Session]
    let breaks: [Break]

    func project(date: Date, calendar: Calendar, dayBoundary: AppDayBoundary,
                 activeSessionID: UUID?, activeFocusSeconds: Int,
                 visualIdentityID: UUID?, explicitDay: Date? = nil) -> FlowDashboardProjection {
        FlowDashboardValueBuilder(calendar: calendar, dayBoundary: dayBoundary).build(
            date: date, sessions: sessions, breaks: breaks,
            activeSessionID: activeSessionID, activeFocusSeconds: activeFocusSeconds,
            visualIdentityID: visualIdentityID, explicitDay: explicitDay
        )
    }
}

nonisolated struct FlowDashboardProjection: Sendable {
    struct Segment: Sendable {
        let id: UUID
        let sessionID: UUID
        let seriesID: UUID
        let storedSegmentID: UUID?
        let startedAt: Date
        let endedAt: Date
        let startFraction: Double
        let endFraction: Double
        let focusSeconds: Int
        let taskID: UUID?
        let areaID: UUID
        let areaName: String
        let colorHex: String
        let symbol: String
        let taskTitle: String
        let isActive: Bool
    }
    struct Break: Sendable {
        let id: UUID
        let storedBreakID: UUID
        let seriesID: UUID
        let startedAt: Date
        let endedAt: Date
        let plannedDurationSeconds: Int
        let isLongBreak: Bool
        let isActive: Bool
    }
    let date: Date
    let totalFocusSeconds: Int
    let flowCount: Int
    let segments: [Segment]
    let breaks: [Break]
    let seriesSpans: [FlowDashboardSeriesSpan]
    let palette: [String]
    let paletteWeights: [Double]
    let dailyVisualSeed: UInt64
}

nonisolated private struct FlowDashboardValueBuilder {
    let calendar: Calendar
    let dayBoundary: AppDayBoundary
    func build(
        date: Date,
        sessions: [FlowDashboardInput.Session],
        breaks storedBreaks: [FlowDashboardInput.Break] = [],
        activeSessionID: UUID? = nil,
        activeFocusSeconds: Int = 0,
        visualIdentityID: UUID? = nil,
        explicitDay: Date? = nil
    ) -> FlowDashboardProjection {
        let day = explicitDay.map(calendar.startOfDay(for:))
            ?? dayBoundary.day(containing: date, calendar: calendar)
        let dayInterval = dayBoundary.interval(for: day, calendar: calendar)
        let dayStart = dayInterval.start
        let nextDay = dayInterval.end
        let dayDuration = max(dayInterval.duration, 1)

        let segments = sessions.flatMap { session -> [FlowDashboardProjection.Segment] in
            guard dayBoundary.contains(session.startedAt, in: day, calendar: calendar),
                  !session.isInterrupted else {
                return []
            }

            let isActive = session.id == activeSessionID
            let resolvedFocusSeconds = isActive
                ? max(session.focusSeconds, activeFocusSeconds)
                : session.focusSeconds

            if !session.segments.isEmpty {
                return session.segments.compactMap { segment in
                    let focusSeconds = segment.endFocusSeconds.map { max(0, $0 - segment.startFocusSeconds) }
                        ?? (isActive ? max(0, resolvedFocusSeconds - segment.startFocusSeconds) : 0)
                    guard focusSeconds > 0 else { return nil }

                    return dashboardSegment(
                        id: segment.id,
                        sessionID: session.id,
                        storedSegmentID: segment.id,
                        context: segment.context,
                        startedAt: segment.startedAt,
                        endedAt: segment.endedAt ?? (isActive ? date : nil),
                        focusSeconds: focusSeconds,
                        isActive: isActive && segment.endedAt == nil,
                        day: dayStart,
                        dayDuration: dayDuration
                    )
                }
            }

            let focusSeconds = isActive && resolvedFocusSeconds < FlowTimerEngine.minimumCreditableFocusDurationSeconds
                ? 0
                : resolvedFocusSeconds
            guard focusSeconds > 0 else { return [] }

            return [dashboardSegment(
                id: session.id,
                sessionID: session.id,
                storedSegmentID: nil,
                context: session.context,
                startedAt: session.startedAt,
                endedAt: isActive && session.endedAt == nil ? date : session.endedAt,
                focusSeconds: focusSeconds,
                isActive: isActive,
                day: dayStart,
                dayDuration: dayDuration
            )]
        }
        .sorted { $0.startFraction < $1.startFraction }

        let sessionIDs = Set(segments.map { $0.sessionID })
        let breaks = storedBreaks.compactMap { flowBreak -> FlowDashboardProjection.Break? in
            guard flowBreak.deletedAt == nil,
                  dayBoundary.contains(flowBreak.startedAt, in: day, calendar: calendar),
                  sessionIDs.contains(flowBreak.previousSessionID) else {
                return nil
            }

            let end = max(flowBreak.adjustedEndAt ?? flowBreak.connectedUntil ?? flowBreak.timerStoppedAt ?? date, flowBreak.startedAt)
            guard end > flowBreak.startedAt else { return nil }

            return FlowDashboardProjection.Break(
                id: flowBreak.id,
                storedBreakID: flowBreak.id,
                seriesID: flowBreak.seriesID,
                startedAt: flowBreak.startedAt,
                endedAt: min(end, nextDay),
                plannedDurationSeconds: flowBreak.plannedDurationSeconds,
                isLongBreak: flowBreak.isLongBreak,
                isActive: flowBreak.timerStoppedAt == nil
            )
        }
        .sorted { $0.startedAt < $1.startedAt }

        let seriesSpans = Dictionary(grouping: segments, by: \.seriesID)
            .compactMap { seriesID, values -> FlowDashboardSeriesSpan? in
                let seriesBreaks = breaks.filter { $0.seriesID == seriesID }
                guard !seriesBreaks.isEmpty,
                      let first = values.map(\.startedAt).min(),
                      let last = values.map(\.endedAt).max() else {
                    return nil
                }

                return FlowDashboardSeriesSpan(
                    id: seriesID,
                    startedAt: min(first, seriesBreaks.map(\.startedAt).min() ?? first),
                    endedAt: max(last, seriesBreaks.map(\.endedAt).max() ?? last)
                )
            }
            .sorted { $0.startedAt < $1.startedAt }

        let totalFocusSeconds = segments.reduce(0) { $0 + $1.focusSeconds }
        let groupedColors = Dictionary(grouping: segments, by: \FlowDashboardProjection.Segment.colorHex)
            .map { colorHex, values in
                (colorHex: colorHex, seconds: values.reduce(0) { $0 + $1.focusSeconds })
            }
            .sorted {
                if $0.seconds != $1.seconds {
                    return $0.seconds > $1.seconds
                }
                return $0.colorHex < $1.colorHex
            }
        let paletteTotal = max(groupedColors.reduce(0) { $0 + $1.seconds }, 1)
        let appearance = DailyFlowAppearance(
            date: day,
            identityID: visualIdentityID,
            calendar: calendar
        )

        return FlowDashboardProjection(
            date: day,
            totalFocusSeconds: totalFocusSeconds,
            flowCount: Set(segments.map { $0.sessionID }).count,
            segments: segments,
            breaks: breaks,
            seriesSpans: seriesSpans,
            palette: groupedColors.map(\.colorHex),
            paletteWeights: groupedColors.map { Double($0.seconds) / Double(paletteTotal) },
            dailyVisualSeed: appearance.seed
        )
    }

    private func dashboardSegment(
        id: UUID,
        sessionID: UUID,
        storedSegmentID: UUID?,
        context: FlowDashboardInput.Context,
        startedAt: Date,
        endedAt: Date?,
        focusSeconds: Int,
        isActive: Bool,
        day: Date,
        dayDuration: TimeInterval
    ) -> FlowDashboardProjection.Segment {
        let start = min(max(startedAt.timeIntervalSince(day) / dayDuration, 0), 1)
        let resolvedEnd = endedAt ?? startedAt.addingTimeInterval(TimeInterval(focusSeconds))
        let end = min(max(resolvedEnd.timeIntervalSince(day) / dayDuration, start), 1)

        return FlowDashboardProjection.Segment(
            id: id,
            sessionID: sessionID,
            seriesID: context.seriesID,
            storedSegmentID: storedSegmentID,
            startedAt: startedAt,
            endedAt: resolvedEnd,
            startFraction: start,
            endFraction: min(1, max(end, start + (1 / dayDuration))),
            focusSeconds: focusSeconds,
            taskID: context.taskID,
            areaID: context.areaID ?? id,
            areaName: context.areaName,
            colorHex: context.colorHex,
            symbol: context.symbol,
            taskTitle: context.taskTitle,
            isActive: isActive
        )
    }
}

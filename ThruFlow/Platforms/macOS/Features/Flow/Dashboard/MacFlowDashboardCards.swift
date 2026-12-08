#if os(macOS)
import Observation
import SwiftData
import SwiftUI

/// Window-owned cache. Observation tracks the specific value each card reads.
@MainActor @Observable
final class MacFlowDashboardCards {
    private(set) var summary: Summary?
    private(set) var stream: Stream?
    private(set) var timeline: Timeline?
    var todoGroups: FlowDashboardTodoGroups?
    var trend: FlowDashboardTrend?
    private(set) var distribution: Distribution?
    @ObservationIgnored private var day: FlowDashboardSnapshot?

    var statisticsPage = DashboardStatisticsPage.distribution {
        didSet { refreshDistribution() }
    }
    var distributionMode = DashboardDistributionMode.task {
        didSet { refreshDistribution() }
    }
    var statisticsVisible = false {
        didSet { refreshDistribution() }
    }
    var requestsTrend: Bool { statisticsVisible && statisticsPage == .trend }

    func apply(_ snapshot: FlowDashboardSnapshot) {
        day = snapshot
        let header = Summary(date: snapshot.date, seconds: snapshot.totalFocusSeconds,
                             blocks: snapshot.blocks, flowCount: snapshot.flowCount)
        if summary != header { summary = header }
        let appearance = Stream(blocks: snapshot.blocks, flowCount: snapshot.flowCount, palette: snapshot.palette,
                                weights: snapshot.paletteWeights, seed: snapshot.dailyVisualSeed, isEmpty: snapshot.totalFocusSeconds == 0)
        if stream != appearance { stream = appearance }
        timeline = Timeline(segments: snapshot.segments, breaks: snapshot.breaks,
                            seriesSpans: snapshot.seriesSpans, sessionGroups: snapshot.sessionGroups)
        refreshDistribution()
    }

    private func refreshDistribution() {
        guard statisticsVisible, statisticsPage == .distribution, let day else { return }
        let value = Distribution(totalFocusSeconds: day.totalFocusSeconds, rows: Self.rows(in: day, mode: distributionMode))
        if distribution != value { distribution = value }
    }

    struct Summary: Equatable {
        let date: Date
        let seconds: Int
        let blocks: Double
        let flowCount: Int
    }

    struct Stream: Equatable {
        let blocks: Double
        let flowCount: Int
        let palette: [String]
        let weights: [Double]
        let seed: UInt64
        let isEmpty: Bool
    }

    struct Timeline {
        let segments: [FlowDashboardSegment]
        let breaks: [FlowDashboardBreak]
        let seriesSpans: [FlowDashboardSeriesSpan]
        let sessionGroups: [FlowDashboardSessionGroup]
    }

    struct Distribution: Equatable {
        let totalFocusSeconds: Int
        let rows: [DashboardDistributionRow]
    }

    private static func rows(in snapshot: FlowDashboardSnapshot, mode: DashboardDistributionMode) -> [DashboardDistributionRow] {
        switch mode {
        case .task:
            snapshot.taskSummaries.map {
                DashboardDistributionRow(
                    id: $0.id,
                    symbol: $0.symbol,
                    title: $0.title,
                    colorHex: $0.colorHex,
                    focusSeconds: $0.focusSeconds
                )
            }
        case .area:
            snapshot.areaSummaries.map {
                DashboardDistributionRow(
                    id: $0.id.uuidString,
                    symbol: $0.symbol,
                    title: $0.name,
                    colorHex: $0.colorHex,
                    focusSeconds: $0.focusSeconds
                )
            }
        }
    }
}

struct DashboardDistributionRow: Identifiable, Equatable {
    let id: String
    let symbol: String
    let title: String
    let colorHex: String
    let focusSeconds: Int
}
#endif

#if os(macOS)
extension MacFlowDashboardCards.Timeline {
    /// A fresh timer has no credited segment yet. Its plan is presentation only;
    /// use real identities so the first recorded projection replaces this shell.
    func presentingActiveFocus(
        session: FlowSession?, timerState: FlowTimerState?, now: Date,
        calendar: Calendar, dayBoundary: AppDayBoundary
    ) -> Self {
        guard let session, !session.isDeleted, session.endedAt == nil,
              let state = timerState, state.startedAt == session.startedAt,
              state.phase == .focusing || (state.phase == .paused && state.phaseBeforePause == .focusing),
              dayBoundary.contains(session.startedAt, in: dayBoundary.day(containing: now, calendar: calendar), calendar: calendar),
              !sessionGroups.contains(where: { $0.id == session.id }) else { return self }
        let storedSegment = (session.segments ?? []).first { $0.endedAt == nil }
        let area = storedSegment?.direction ?? session.direction
        let todo = storedSegment?.todo ?? session.todo
        let start = storedSegment?.startedAt ?? session.startedAt
        let end = max(start, state.phase == .paused ? (state.pausedAt ?? now) : now)
        let seriesID = session.seriesID ?? session.id
        let name = area?.name ?? String(localized: "その他")
        let title = todo.map { TodoDisplay.title(for: $0) } ?? "(\(name))"
        let segment = FlowDashboardSegment(
            id: storedSegment?.id ?? session.id, session: session, seriesID: seriesID,
            storedSegment: storedSegment, startedAt: start, endedAt: end,
            startFraction: 0, endFraction: 0, focusSeconds: 0,
            taskID: todo?.id, areaID: area?.id ?? storedSegment?.id ?? session.id,
            areaName: name, colorHex: area?.colorHex ?? "#8E8E93",
            symbol: area?.symbolName ?? "📥", taskTitle: title, isActive: true
        )
        var spans = seriesSpans
        if let index = spans.firstIndex(where: { $0.id == seriesID }) {
            let span = spans[index]
            spans[index] = FlowDashboardSeriesSpan(id: seriesID, startedAt: min(span.startedAt, start), endedAt: max(span.endedAt, end))
        } else if breaks.contains(where: { $0.seriesID == seriesID }) {
            let seriesBreaks = breaks.filter { $0.seriesID == seriesID }
            spans.append(FlowDashboardSeriesSpan(
                id: seriesID, startedAt: min(start, seriesBreaks.map(\.startedAt).min() ?? start),
                endedAt: max(end, seriesBreaks.map(\.endedAt).max() ?? end)
            ))
        }
        return Self(segments: segments + [segment], breaks: breaks, seriesSpans: spans,
                    sessionGroups: sessionGroups + [FlowDashboardSessionGroup(
                        id: session.id, startedAt: start, endedAt: end, segments: [segment], isActive: true
                    )])
    }
}
#endif

#if os(macOS)
import Observation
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

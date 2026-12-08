#if os(iOS)
import Observation
import SwiftUI

/// Each window retains its own selections and independently observed card values.
@MainActor @Observable
final class IOSFlowDashboardCards {
    private(set) var isLoaded = false
    private(set) var summary: Summary?
    private(set) var stream: Stream? = .init(
        blocks: 0, flowCount: 0, palette: ["#0A84FF", "#30D158", "#64D2FF"],
        paletteWeights: [1, 1, 1], dailyVisualSeed: 0, isEmpty: true
    )
    private(set) var timeline: Timeline?
    var activeAreas: [Area] = []
    var selectedTodo: Todo?
    var selectedArea: Area?
    var recentRecords: IOSFlowRecentRecords?
    var wallClockRevision = Date.now
    var requestedAppDay: Date?
    var todoGroups: FlowDashboardTodoGroups?
    var trend: Trend?
    private(set) var distribution: Distribution?
    @ObservationIgnored private var day: FlowDashboardSnapshot?

    var taskFilter = IOSDashboardTaskFilter.task
    var statisticsPage = IOSDashboardStatisticsPage.distribution {
        didSet { refreshDistribution() }
    }
    var distributionMode = IOSDashboardDistributionMode.task {
        didSet { refreshDistribution() }
    }
    var statisticsVisible = false {
        didSet { refreshDistribution() }
    }
    var requestsTrend: Bool { statisticsVisible && statisticsPage == .trend }

    func apply(_ snapshot: FlowDashboardSnapshot) {
        day = snapshot
        isLoaded = true
        let header = Summary(date: snapshot.date, totalFocusSeconds: snapshot.totalFocusSeconds, blocks: snapshot.blocks)
        if summary != header { summary = header }
        let appearance = Stream(blocks: snapshot.blocks, flowCount: snapshot.flowCount,
                                palette: snapshot.palette, paletteWeights: snapshot.paletteWeights,
                                dailyVisualSeed: snapshot.dailyVisualSeed, isEmpty: snapshot.totalFocusSeconds == 0)
        if stream != appearance { stream = appearance }
        timeline = Timeline(segments: snapshot.segments, breaks: snapshot.breaks,
                            seriesSpans: snapshot.seriesSpans, sessionGroups: snapshot.sessionGroups)
        refreshDistribution()
    }

    private func refreshDistribution() {
        guard statisticsVisible, statisticsPage == .distribution, let day else { return }
        let rows: [IOSDashboardDistributionRow]
        switch distributionMode {
        case .task:
            rows = day.taskSummaries.map {
                IOSDashboardDistributionRow(id: $0.id, symbol: $0.symbol, title: $0.title,
                                             colorHex: $0.colorHex, focusSeconds: $0.focusSeconds)
            }
        case .area:
            rows = day.areaSummaries.map {
                IOSDashboardDistributionRow(id: $0.id.uuidString, symbol: $0.symbol, title: $0.name,
                                             colorHex: $0.colorHex, focusSeconds: $0.focusSeconds)
            }
        }
        let value = Distribution(totalFocusSeconds: day.totalFocusSeconds, rows: rows)
        if distribution != value { distribution = value }
    }

    struct Summary: Equatable {
        let date: Date
        let totalFocusSeconds: Int
        let blocks: Double
    }
    struct Stream: Equatable {
        let blocks: Double
        let flowCount: Int
        let palette: [String]
        let paletteWeights: [Double]
        let dailyVisualSeed: UInt64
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
        let rows: [IOSDashboardDistributionRow]
    }
    struct Trend {
        let days: [DashboardStatisticsDay]
        let comparison: DashboardStatisticsComparison
    }
}
#endif

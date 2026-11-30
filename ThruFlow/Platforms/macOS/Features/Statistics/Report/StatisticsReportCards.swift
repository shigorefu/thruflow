#if os(macOS)
import SwiftUI

/// Survives offscreen chart eviction. Only the control reading a given option observes its changes.
@MainActor @Observable
final class MacStatisticsChartOptions {
    var distributionDimension: StatisticsDistributionDimension = .task {
        didSet {
            if oldValue != distributionDimension { distributionItemID = nil }
        }
    }
    var distributionItemID: String?
    var trendMode: StatisticsQualityMode = .flow
    var dotsMode: StatisticsMode = .flow
}

struct StatisticsReportCards: View {
    let cards: StatisticsPresentationCards
    let presentationID: StatisticsCardPresentationID
    let showsLoading: Bool
    let reportWidth: CGFloat
    let viewportHeight: CGFloat
    let periodTitle: String
    let today: Date
    let presentationPeriod: StatisticsPeriod
    let usesCustomRange: Bool
    let usesCompactCustomGrid: Bool
    let marksOutsideMonth: Bool
    @Bindable var chartOptions: MacStatisticsChartOptions
    let onSelectHistoryDate: (Date) -> Void
    let onRequestCards: (Set<StatisticsCardKind>, Bool) -> Void

    private var isCompact: Bool { reportWidth >= 610 }
    private var spacing: CGFloat { isCompact ? 10 : 16 }
    private var pairsBottomCards: Bool { reportWidth >= 1100 }
    private var pairsAnalysisCards: Bool { reportWidth >= 700 && viewportHeight >= 650 }
    private var distributionWidth: CGFloat {
        pairsAnalysisCards ? StatisticsReportLayout.distributionWidth(for: reportWidth, spacing: spacing) : reportWidth
    }
    private var calendarWidth: CGFloat {
        pairsBottomCards ? (reportWidth - spacing) / 2 : reportWidth
    }

    var body: some View {
        StatisticsReportLayout(
            spacing: spacing, pairsBottomCards: pairsBottomCards,
            pairsAnalysisCards: pairsAnalysisCards
        ) {
            // Stable wrappers preserve slot identity, including partially available reports.
            exposedCard([.summary], isReady: cards.summary != nil, placeholderHeight: isCompact ? 106 : 180) { animatesReveal in
                StatisticsCardSlot(
                    value: cards.summary, id: presentationID, placeholderHeight: isCompact ? 106 : 180,
                    showsLoading: showsLoading, animatesReveal: animatesReveal
                ) { summary in
                    StatisticsSummaryCard(
                        title: periodTitle,
                        summary: summary.summary,
                        previousSummary: summary.previousSummary,
                        availableWidth: reportWidth,
                        compact: isCompact
                    )
                }
            }
            exposedCard([.dailyFocus], isReady: cards.dailyFocus != nil, placeholderHeight: isCompact ? 170 : 270) { dailyFocusCard(animatesReveal: $0) }
            exposedCard([.distribution], isReady: cards.distribution != nil, placeholderHeight: isCompact ? 170 : 270) { distributionCard(animatesReveal: $0) }
                .id("screenshot-statistics-breakdown")
            exposedCard([.trend], isReady: cards.trend != nil, placeholderHeight: 330) { trendCard(animatesReveal: $0) }
                .id("screenshot-statistics-trend")
            exposedCard([.days], isReady: cards.days != nil, placeholderHeight: 140) { calendarCard(animatesReveal: $0) }
                .id("screenshot-statistics-dots")
            exposedCard([.habits, .estimateAccuracy], isReady: cards.habits != nil && cards.estimateAccuracy != nil, placeholderHeight: isCompact ? 280 : 400) { bottomMetricsCard(animatesReveal: $0) }
        }
    }

    private func exposedCard<Content: View>(
        _ kinds: Set<StatisticsCardKind>, isReady: Bool, placeholderHeight: CGFloat,
        @ViewBuilder content: @escaping (Bool) -> Content
    ) -> some View {
        StatisticsExposedCard(
            kinds: kinds, presentationID: presentationID, viewportHeight: viewportHeight,
            placeholderHeight: placeholderHeight, isReady: isReady, onExposure: onRequestCards, content: content
        )
    }

    private func dailyFocusCard(animatesReveal: Bool) -> some View {
        StatisticsCardSlot(
            value: cards.dailyFocus, id: presentationID, placeholderHeight: isCompact ? 170 : 270,
            showsLoading: showsLoading, fillsRow: true, animatesReveal: animatesReveal
        ) { points in
            StatisticsDailyFocusCard(
                points: points, compact: isCompact, plotHeight: isCompact ? 90 : 190, expandsPlot: true
            )
        }
    }

    private func distributionCard(animatesReveal: Bool) -> some View {
        StatisticsCardSlot(
            value: cards.distribution, id: presentationID, placeholderHeight: isCompact ? 170 : 270,
            showsLoading: showsLoading, fillsRow: pairsAnalysisCards, animatesReveal: animatesReveal
        ) { distribution in
            StatisticsDistributionOptions(selection: $chartOptions.distributionDimension) { selection, options in
                StatisticsDistributionCard(
                    dimension: selection,
                    options: options,
                    items: selection.wrappedValue.items(in: distribution),
                    totalFocusSeconds: distribution.totalFocusSeconds,
                    availableWidth: distributionWidth,
                    compact: isCompact,
                    selectedItemID: $chartOptions.distributionItemID
                )
            }
        }
    }

    private func trendCard(animatesReveal: Bool) -> some View {
        StatisticsCardSlot(
            value: cards.trend, id: presentationID, placeholderHeight: 330,
            showsLoading: showsLoading, fillsRow: true, animatesReveal: animatesReveal
        ) { trend in
            StatisticsTrendCard(
                mode: $chartOptions.trendMode, trend: trend, today: today, availableWidth: reportWidth,
                compact: isCompact, expandsPlot: true
            )
        }
    }

    private func calendarCard(animatesReveal: Bool) -> some View {
        StatisticsCardSlot(
            value: cards.days, id: presentationID, placeholderHeight: 140,
            showsLoading: showsLoading, fillsRow: pairsBottomCards, animatesReveal: animatesReveal
        ) { days in
            StatisticsDotsCard(
                mode: $chartOptions.dotsMode,
                period: presentationPeriod,
                compact: isCompact,
                availableWidth: calendarWidth,
                usesCompactCustomGrid: usesCompactCustomGrid,
                usesCustomRange: usesCustomRange,
                marksOutsideMonth: marksOutsideMonth,
                flowDays: days.flow,
                achievementDays: days.achievement,
                maximumInteractiveDate: today,
                onSelectDate: onSelectHistoryDate
            )
            .id(presentationPeriod)
        }
    }

    private func bottomMetricsCard(animatesReveal: Bool) -> some View {
        StatisticsBottomMetricsCards(
            cards: cards, id: presentationID, showsLoading: showsLoading,
            compact: isCompact, spacing: spacing,
            habitsPlaceholderHeight: isCompact ? 150 : 230,
            estimatePlaceholderHeight: isCompact ? 110 : 150,
            fillsRow: pairsBottomCards, animatesReveal: animatesReveal
        )
    }
}

/// Keep offscreen Charts out of layout work while retaining the last measured
/// row height, so scrolling does not rebuild the entire report or move its rows.
private struct StatisticsExposedCard<Content: View>: View {
    let kinds: Set<StatisticsCardKind>
    let presentationID: StatisticsCardPresentationID
    let viewportHeight: CGFloat
    let placeholderHeight: CGFloat
    let isReady: Bool
    let onExposure: (Set<StatisticsCardKind>, Bool) -> Void
    @ViewBuilder let content: (Bool) -> Content
    @State private var didReveal = false
    @State private var isExposed = false
    @State private var measuredHeight: CGFloat?

    private var rendersContent: Bool {
        presentationID.isVisible && (isExposed || ScreenshotMode.isEnabled())
    }

    var body: some View {
        Group {
            if rendersContent {
                content(!didReveal)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        if height > 0 { measuredHeight = height }
                    }
            } else {
                Color.clear.frame(height: measuredHeight ?? placeholderHeight)
            }
        }
        .onGeometryChange(for: Bool.self) { geometry in
            let frame = geometry.frame(in: .named("statistics-report-viewport"))
            return frame.maxY > 0 && frame.minY < viewportHeight
        } action: { isExposed = $0 }
        .onChange(of: presentationID.filter) { _, _ in didReveal = false }
        .onChange(of: presentationID.calendar) { _, _ in didReveal = false }
        .onChange(of: presentationID.dayBoundary) { _, _ in didReveal = false }
        .onChange(of: rendersContent, initial: true) { _, exposed in
            if !exposed && isReady { didReveal = true }
            onExposure(kinds, exposed)
        }
        .onDisappear { onExposure(kinds, false) }
    }
}

/// Keeps card identity stable while pairing rows only when the viewport has room.
private nonisolated struct StatisticsReportLayout: Layout {
    let spacing: CGFloat
    let pairsBottomCards: Bool
    let pairsAnalysisCards: Bool

    private var rows: [[Int]] {
        var rows = [[0]]
        rows += pairsAnalysisCards ? [[1, 2]] : [[1], [2]]
        rows.append([3])
        rows += pairsBottomCards ? [[4, 5]] : [[4], [5]]
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 610
        let heights = rowHeights(width: width, subviews: subviews)
        return CGSize(width: width, height: totalHeight(heights))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let heights = rowHeights(width: bounds.width, subviews: subviews)
        var y = bounds.minY
        for (index, row) in rows.enumerated() {
            var x = bounds.minX
            for card in row {
                let width = cardWidth(card, in: row, width: bounds.width)
                subviews[card].place(
                    at: CGPoint(x: x, y: y), anchor: .topLeading,
                    proposal: ProposedViewSize(width: width, height: card >= 4 && !pairsBottomCards ? nil : heights[index])
                )
                x += width + spacing
            }
            if heights[index] > 0 { y += heights[index] + spacing }
        }
    }

    private func rowHeights(width: CGFloat, subviews: Subviews) -> [CGFloat] {
        rows.map { row in
            row.map { card in
                subviews[card].sizeThatFits(ProposedViewSize(
                    width: cardWidth(card, in: row, width: width), height: nil
                )).height
            }.max() ?? 0
        }
    }

    private func cardWidth(_ card: Int, in row: [Int], width: CGFloat) -> CGFloat {
        guard row.count > 1 else { return width }
        let availableWidth = max(0, width - spacing)
        if card == 1 { return availableWidth - Self.distributionWidth(for: width, spacing: spacing) }
        if card == 2 { return Self.distributionWidth(for: width, spacing: spacing) }
        return availableWidth / 2
    }

    static func distributionWidth(for width: CGFloat, spacing: CGFloat) -> CGFloat {
        min(520, max(0, width - spacing) * 0.42)
    }

    private func totalHeight(_ heights: [CGFloat]) -> CGFloat {
        heights.reduce(0, +) + CGFloat(max(0, heights.filter { $0 > 0 }.count - 1)) * spacing
    }
}
#endif

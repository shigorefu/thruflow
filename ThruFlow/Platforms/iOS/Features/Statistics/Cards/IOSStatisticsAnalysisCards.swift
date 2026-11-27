#if os(iOS)
import SwiftUI

struct IOSStatisticsAnalysisCards {
    let cards: StatisticsPresentationCards
    let id: StatisticsCardPresentationID
    let showsLoading: Bool
    let periodTitle: String
    let today: Date
    let presentationPeriod: StatisticsPeriod
    let marksOutsideMonth: Bool
    let usesCustomRange: Bool
    let compact: Bool
    let availableWidth: CGFloat
    @Binding var trendMode: StatisticsQualityMode
    @Binding var distributionDimension: StatisticsDistributionDimension
    @Binding var dotsMode: StatisticsMode
    let onSelectDay: (IOSStatisticsContributionDay) -> Void

    var bottomMetrics: some View {
        StatisticsBottomMetricsCards(
            cards: cards, id: id, showsLoading: showsLoading,
            compact: compact, spacing: compact ? 6 : 16,
            habitsPlaceholderHeight: 180, estimatePlaceholderHeight: compact ? 105 : 165
        )
    }

    var overview: some View {
        StatisticsCardSlot(
            value: cards.summary,
            id: id,
            placeholderHeight: compact ? 100 : 200,
            showsLoading: showsLoading
        ) { summary in
            IOSStatisticsSummaryCard(
                title: periodTitle,
                summary: summary.summary,
                previousSummary: summary.previousSummary,
                compact: compact
            )
        }
    }

    var dailyFocus: some View {
        StatisticsCardSlot(
            value: cards.dailyFocus,
            id: id,
            placeholderHeight: compact ? 140 : 230,
            showsLoading: showsLoading, fillsRow: compact
        ) { points in
            StatisticsDailyFocusCard(points: points, compact: compact)
        }
    }

    var trend: some View {
        StatisticsCardSlot(
            value: cards.trend,
            id: id,
            placeholderHeight: compact ? 175 : 340,
            showsLoading: showsLoading, fillsRow: compact
        ) { trend in
            IOSStatisticsTrendCard(
                mode: $trendMode,
                trend: trend,
                today: today,
                availableWidth: availableWidth,
                compact: compact
            )
        }
        .id("screenshot-statistics-trend")
    }

    var distribution: some View {
        StatisticsCardSlot(
            value: cards.distribution,
            id: id,
            placeholderHeight: compact ? 180 : 280,
            showsLoading: showsLoading, fillsRow: compact
        ) { distribution in
            StatisticsDistributionOptions(selection: $distributionDimension) { selection, options in
                IOSStatisticsDistributionCard(
                    dimension: selection,
                    options: options,
                    items: selection.wrappedValue.items(in: distribution),
                    totalFocusSeconds: distribution.totalFocusSeconds,
                    compact: compact
                )
            }
        }
        .id("screenshot-statistics-breakdown")
    }

    var dots: some View {
        StatisticsCardSlot(
            value: cards.days,
            id: id,
            placeholderHeight: 160,
            showsLoading: showsLoading, fillsRow: compact
        ) { days in
            IOSStatisticsDotsCard(
                mode: $dotsMode,
                period: presentationPeriod,
                marksOutsideMonth: marksOutsideMonth,
                usesCustomRange: usesCustomRange,
                flowDays: days.flow,
                achievementDays: days.achievement,
                maximumInteractiveDate: today,
                compact: compact,
                onSelectDay: onSelectDay
            )
        }
        .id("screenshot-statistics-dots")
    }
}

/// Keeps both cards mounted while changing between stacked and paired presentation.
nonisolated struct IOSStatisticsDailyDistributionLayout: Layout {
    let compact: Bool
    private var spacing: CGFloat { compact ? 6 : 16 }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = max(0, proposal.width ?? 650)
        let heights = cardSizes(width: width, subviews: subviews).map(\.height).filter { $0 > 0 }
        let height = compact
            ? heights.max() ?? 0
            : heights.reduce(0, +) + CGFloat(max(0, heights.count - 1)) * spacing
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = cardSizes(width: bounds.width, subviews: subviews)
        var offset: CGFloat = 0
        var hasPlacedVisibleCard = false
        for (index, subview) in subviews.enumerated() {
            let size = sizes[index]
            guard size.height > 0 else {
                subview.place(at: bounds.origin, anchor: .topLeading, proposal: .zero)
                continue
            }
            if hasPlacedVisibleCard { offset += spacing }
            subview.place(
                at: CGPoint(x: bounds.minX + (compact ? offset : 0), y: bounds.minY + (compact ? 0 : offset)),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: size.width, height: compact ? bounds.height : size.height)
            )
            offset += compact ? size.width : size.height
            hasPlacedVisibleCard = true
        }
    }

    private func cardSizes(width: CGFloat, subviews: Subviews) -> [CGSize] {
        let distributionWidth = min(520, max(0, width - spacing) * 0.42)
        var sizes = subviews.enumerated().map { index, subview in
            let cardWidth = compact
                ? (index == 0 ? max(0, width - spacing - distributionWidth) : distributionWidth)
                : width
            let height = subview.sizeThatFits(ProposedViewSize(width: cardWidth, height: nil)).height
            return CGSize(width: cardWidth, height: height)
        }
        if compact, sizes.filter({ $0.height > 0 }).count == 1,
           let index = sizes.firstIndex(where: { $0.height > 0 }) {
            sizes[index] = CGSize(
                width: width,
                height: subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil)).height
            )
        }
        return sizes
    }
}
#endif

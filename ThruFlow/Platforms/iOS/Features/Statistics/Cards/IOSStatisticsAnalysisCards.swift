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

#endif

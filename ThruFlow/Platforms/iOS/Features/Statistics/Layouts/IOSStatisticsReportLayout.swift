#if os(iOS)
import SwiftUI

/// Owns report ordering, card visibility demand and adaptive report spacing.
struct IOSStatisticsReportLayout<PeriodNavigation: View>: View {
    let analysis: IOSStatisticsAnalysisCards
    let compact: Bool
    let showsFailure: Bool
    @Binding var requestedCards: Set<StatisticsCardKind>
    @Binding var reportWidth: CGFloat
    @ViewBuilder let periodNavigation: () -> PeriodNavigation

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: compact ? 6 : 16) {
                periodNavigation()

                analysis.overview
                    .onAppear { requestedCards.insert(.summary) }
                    .onDisappear { requestedCards.remove(.summary) }
                IOSStatisticsDailyDistributionLayout(compact: compact) {
                    analysis.dailyFocus
                    analysis.distribution
                }
                .onAppear { requestedCards.formUnion([.dailyFocus, .distribution]) }
                .onDisappear { requestedCards.subtract([.dailyFocus, .distribution]) }
                analysis.trend
                    .onAppear { requestedCards.insert(.trend) }
                    .onDisappear { requestedCards.remove(.trend) }
                analysis.dots
                    .onAppear { requestedCards.insert(.days) }
                    .onDisappear { requestedCards.remove(.days) }
                analysis.bottomMetrics
                    .onAppear { requestedCards.formUnion([.habits, .estimateAccuracy]) }
                    .onDisappear { requestedCards.subtract([.habits, .estimateAccuracy]) }

                if showsFailure {
                    ContentUnavailableView(
                        String(localized: "データを読み込めませんでした。"),
                        systemImage: "exclamationmark.triangle"
                    )
                    .frame(maxWidth: .infinity)
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { reportWidth = $0 }
            .padding(.horizontal, 16)
            .padding(.vertical, compact ? 4 : 12)
            .frame(maxWidth: 1_000)
            .frame(maxWidth: .infinity)
        }
    }
}
#endif

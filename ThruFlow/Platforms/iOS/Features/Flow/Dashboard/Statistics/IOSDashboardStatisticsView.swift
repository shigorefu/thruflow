#if os(iOS)
import SwiftUI

struct IOSDashboardStatisticsView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var cards: IOSFlowDashboardCards
    let isVisible: Bool
    @State private var exposed = false
    @State private var entryEdge: Edge = .trailing

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Label(String(localized: "統計"), systemImage: "chart.bar.xaxis")
                    .font(.headline)
                Spacer()
                HStack(spacing: 5) {
                    ForEach(IOSDashboardStatisticsPage.allCases) { value in
                        Circle()
                            .fill(value == cards.statisticsPage ? Color.accentColor : Color.secondary.opacity(0.25))
                            .frame(width: 5, height: 5)
                    }
                }
            }

            ZStack(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(cards.statisticsPage.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    pageContent
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .id(cards.statisticsPage)
                .transition(reduceMotion ? .identity : .push(from: entryEdge))
            }
            .clipped()
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 330, alignment: .topLeading)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 16))
        .onIOSFlowViewportChange { exposed = $0 }
        .task(id: isVisible && exposed) {
            guard !Task.isCancelled else { return }
            cards.statisticsVisible = isVisible && exposed
        }
        .onDisappear { cards.statisticsVisible = false }
        .iosHorizontalPeriodSwipe { offset in
            movePage(offset)
        }
    }

    @ViewBuilder
    private var pageContent: some View {
        switch cards.statisticsPage {
        case .distribution:
            if let snapshot = cards.distribution {
                IOSDashboardDistributionPage(
                    snapshot: snapshot,
                    distributionMode: $cards.distributionMode
                )
            } else {
                loadingPage
            }
        case .trend:
            if let trend = cards.trend {
                IOSDashboardTrendPage(trend: trend)
            } else {
                loadingPage
            }
        case .achievement:
            if let todoGroups = cards.todoGroups {
                IOSDashboardAchievementPage(todoGroups: todoGroups)
            } else {
                loadingPage
            }
        }
    }

    private var loadingPage: some View {
        ProgressView()
            .frame(maxWidth: .infinity, minHeight: 220)
    }

    private func movePage(_ offset: Int) {
        let pages = IOSDashboardStatisticsPage.allCases
        guard let current = pages.firstIndex(of: cards.statisticsPage) else { return }
        let next = (current + offset + pages.count) % pages.count
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.22)) {
            entryEdge = offset > 0 ? .trailing : .leading
            cards.statisticsPage = pages[next]
        }
    }

}

enum IOSDashboardStatisticsPage: Int, CaseIterable, Identifiable {
    case distribution
    case trend
    case achievement

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .distribution: String(localized: "時間配分")
        case .trend: String(localized: "Flow推移")
        case .achievement: String(localized: "達成状況")
        }
    }
}
#endif

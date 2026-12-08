#if os(iOS)
import SwiftUI

struct IOSFlowTodayCard: View {
    let cards: IOSFlowDashboardCards
    let isVisible: Bool
    let onOpenHistory: (IOSFlowTimelineSelection) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            IOSFlowTodaySummary(cards: cards)

            VStack(spacing: 12) {
                IOSFlowTodayStream(cards: cards, isVisible: isVisible)
                if cards.isLoaded {
                    IOSFlowTodayTimeline(cards: cards, isVisible: isVisible, onOpenHistory: onOpenHistory)
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
            }
        }
        .padding(14)
        .frame(minHeight: nil, alignment: .topLeading)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 16))
    }

}

private struct IOSFlowTodaySummary: View {
    let cards: IOSFlowDashboardCards
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "今日のFlow"))
                    .font(.headline)
                Text(cards.summary?.date ?? .now, format: .dateTime.month().day().weekday())
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()
            if let snapshot = cards.summary {
                metric(value: focusText(snapshot.totalFocusSeconds), label: String(localized: "集中時間"))
                metric(value: blockText(snapshot.blocks), label: String(localized: "ブロック"))
            }
        }
    }

    private func metric(value: String, label: String) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(value)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func focusText(_ seconds: Int) -> String {
        let minutes = seconds / 60
        return minutes >= 60 ? "\(minutes / 60):\(String(format: "%02d", minutes % 60))" : "\(minutes)\(String(localized: "分"))"
    }

    private func blockText(_ blocks: Double) -> String {
        blocks.formatted(.number.precision(.fractionLength(blocks.rounded() == blocks ? 0 : 1)))
    }
}

private struct IOSFlowTodayStream: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var activeFlowStore: ActiveFlowStore
    @State private var exposed = false
    let cards: IOSFlowDashboardCards
    let isVisible: Bool

    var body: some View {
        if let snapshot = cards.stream {
            IOSFlowStreamView(
                snapshot: snapshot,
                isActive: activeFlowStore.phase == .focusing,
                mode: activeFlowStore.selectedMode,
                breakStyle: activeFlowStore.flowStreamBreakStyle,
                breakInteraction: activeFlowStore.flowBreakInteraction,
                isRenderingEnabled: isVisible && exposed
            )
            .frame(height: 142)
            .background {
                modeSurfaceTint.animation(reduceMotion ? nil : .smooth(duration: 0.28), value: activeFlowStore.selectedMode)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .onIOSFlowViewportChange { exposed = $0 }
        }
    }

    private var modeSurfaceTint: Color {
        switch activeFlowStore.selectedMode {
        case .sprint, .adaptive: Color.orange.opacity(0.035)
        case .twentyFiveFive: Color.cyan.opacity(0.035)
        case .fiftyTen: Color.indigo.opacity(0.045)
        }
    }
}

private struct IOSFlowTodayTimeline: View {
    @State private var exposed = false
    let cards: IOSFlowDashboardCards
    let isVisible: Bool
    let onOpenHistory: (IOSFlowTimelineSelection) -> Void
    var body: some View {
        if let snapshot = cards.timeline {
            IOSFlowTimelineView(snapshot: snapshot, isVisible: isVisible && exposed, onOpenHistory: onOpenHistory)
                .onIOSFlowViewportChange { exposed = $0 }
        }
    }
}
#endif

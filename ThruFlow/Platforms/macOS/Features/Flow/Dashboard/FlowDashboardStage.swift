#if os(macOS)
import SwiftUI

struct FlowDashboardStage: View {
    let cards: MacFlowDashboardCards
    let isVisible: Bool
    let isActive: Bool
    let isSelected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            FlowDaySummary(cards: cards)
            FlowStreamCard(cards: cards, isVisible: isVisible, isActive: isActive)
            FlowTimelineCard(cards: cards, isVisible: isActive, isSelected: isSelected)
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.primary.opacity(0.035))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color.primary.opacity(0.08))
        }
    }
}

extension View {
    func onFlowCardVisibilityChange(_ action: @escaping (Bool) -> Void) -> some View {
        onGeometryChange(for: Bool.self) { geometry in
            guard let viewport = geometry.bounds(of: .scrollView) else { return true }
            return CGRect(origin: .zero, size: geometry.size).intersects(viewport)
        } action: { action($0) }
    }
}

private struct FlowDaySummary: View {
    let cards: MacFlowDashboardCards
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.appDayBoundary) private var dayBoundary

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(String(localized: "今日のFlow"))
                    .font(.title2.weight(.semibold))
                Text(dateText(cards.summary?.date ?? dayBoundary.day(containing: .now, calendar: calendar)))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Group {
                if let summary = cards.summary {
                    metric(value: focusText(summary.seconds), label: String(localized: "集中時間"))
                    metric(value: blockText(summary.blocks), label: String(localized: "ブロック"))
                    metric(value: "\(summary.flowCount)", label: String(localized: "集中回数"))
                }
            }
            .productContentFade(on: cards.summary != nil)
        }
    }

    private func metric(value: String, label: String) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(value)
                .font(.headline.weight(.semibold))
                .monospacedDigit()
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func dateText(_ date: Date) -> String {
        date.formatted(.dateTime.locale(locale).month(.wide).day().weekday(.wide))
    }

    private func blockText(_ blocks: Double) -> String {
        let rounded = (blocks * 10).rounded() / 10
        return rounded == rounded.rounded() ? "\(Int(rounded))" : String(format: "%.1f", rounded)
    }
}

private struct FlowStreamCard: View {
    let cards: MacFlowDashboardCards
    let isVisible: Bool
    let isActive: Bool
    @State private var isInViewport = true
    @EnvironmentObject private var activeFlowStore: ActiveFlowStore

    var body: some View {
        let appearance = cards.stream
        let focusing = activeFlowStore.phase == .focusing
        ZStack(alignment: .bottomLeading) {
            FlowStreamView(
                blocks: appearance?.blocks ?? 0,
                flowCount: appearance?.flowCount ?? 0,
                palette: appearance?.palette ?? ["#0A84FF", "#30D158", "#64D2FF"],
                paletteWeights: appearance?.weights ?? [1, 1, 1],
                dailySeed: appearance?.seed ?? 0,
                isActive: focusing,
                mode: activeFlowStore.selectedMode,
                breakStyle: activeFlowStore.flowStreamBreakStyle,
                breakInteraction: activeFlowStore.flowBreakInteraction,
                isRenderingEnabled: isVisible && isInViewport && (focusing || (isActive && appearance != nil))
            )

            if appearance?.isEmpty == true {
                Text(String(localized: "Flowを始めると、今日のフローがここから育ちます"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(12)
            }
        }
        .frame(minHeight: 185, idealHeight: 200, maxHeight: 215)
        .background(modeSurfaceTint)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .onFlowCardVisibilityChange { isInViewport = $0 }
    }

    private var modeSurfaceTint: Color {
        switch activeFlowStore.selectedMode {
        case .sprint, .adaptive:
            Color.orange.opacity(0.035)
        case .twentyFiveFive:
            Color.cyan.opacity(0.035)
        case .fiftyTen:
            Color.indigo.opacity(0.045)
        }
    }
}

private struct FlowTimelineCard: View {
    let cards: MacFlowDashboardCards
    let isVisible: Bool
    let isSelected: Bool
    @State private var isInViewport = true
    @EnvironmentObject private var activeFlowStore: ActiveFlowStore
    @EnvironmentObject private var settings: AppSettings
    @State private var hoveredItem: TimelineItem?
    @State private var selectedItem: TimelineItem?
    @State private var inspectedSegment: FlowDashboardSegment?
    @State private var timelineDate = Date.now

    var body: some View {
        Group {
            if let timeline = cards.timeline {
                FlowDashboardTimeline(snapshot: timeline, now: timelineDate,
                                      hoveredTimelineItem: $hoveredItem, selectedTimelineItem: $selectedItem,
                                      onInspectSegment: { inspectedSegment = $0 })
                    .task(id: TimelineClockID(isVisible: isVisible && isInViewport,
                                             showsPlannedEnd: settings.showsTimelinePlannedEnd,
                                             timerState: activeFlowStore.timerState)) {
                        let schedule = FlowDashboardTimelineSchedule(
                            isVisible: isVisible && isInViewport,
                            showsPlannedEnd: settings.showsTimelinePlannedEnd,
                            timerState: activeFlowStore.timerState
                        )
                        // Keep the visual tree outside TimelineView: its minute
                        // cadence also throttles insertion/width animations.
                        do {
                            timelineDate = .now
                            while !Task.isCancelled {
                                // Derive the next deadline from the current wall
                                // clock after a long sleep; never replay missed ticks.
                                var deadlines = schedule.entries(from: .now, mode: .normal).makeIterator()
                                _ = deadlines.next()
                                guard let deadline = deadlines.next() else { return }
                                try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow)))
                                guard !Task.isCancelled else { return }
                                timelineDate = .now
                            }
                        } catch { }
                    }
            } else {
                FlowDashboardLoadingView()
            }
        }
        .productContentFade(on: cards.timeline != nil)
        .onFlowCardVisibilityChange { isInViewport = $0 }
        .sheet(item: $inspectedSegment) {
            FlowHistoryInspectorView(session: $0.session, segment: $0.storedSegment)
        }
        .onChange(of: isSelected) { _, selected in
            if !selected { inspectedSegment = nil }
        }
    }
}

private struct TimelineClockID: Equatable {
    let isVisible: Bool
    let showsPlannedEnd: Bool
    let timerState: FlowTimerState?
}

func focusText(_ seconds: Int) -> String {
    let hours = seconds / 3_600
    let minutes = (seconds % 3_600) / 60
    return hours > 0 ? String(localized: "\(hours)時間\(minutes)分") : String(localized: "\(minutes)分")
}
#endif

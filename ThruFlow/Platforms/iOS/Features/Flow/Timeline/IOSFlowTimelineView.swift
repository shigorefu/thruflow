#if os(iOS)
import SwiftUI

struct IOSFlowTimelineView: View {
    let snapshot: IOSFlowDashboardCards.Timeline
    let isVisible: Bool
    let onOpenHistory: (IOSFlowTimelineSelection) -> Void

    @Environment(\.calendar) private var calendar
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var activeFlowStore: ActiveFlowStore
    @EnvironmentObject private var settings: AppSettings
    @State private var selectedTimelineItem: IOSFlowTimelineSelection?
    @State private var historyOpenTask: Task<Void, Never>?
    @State private var selectedAnchorX: CGFloat = 0.5

    var body: some View {
        TimelineView(FlowDashboardTimelineSchedule(
            isVisible: isVisible,
            showsPlannedEnd: settings.showsTimelinePlannedEnd,
            timerState: activeFlowStore.timerState
        )) { timeline in
            timelineContent(now: isVisible ? timeline.date : .now)
        }
        .id(isVisible)
        .onDisappear { historyOpenTask?.cancel() }
        .onChange(of: isVisible) { _, visible in
            if !visible {
                selectedTimelineItem = nil
                historyOpenTask?.cancel()
                historyOpenTask = nil
            }
        }
    }

    private func timelineContent(now: Date) -> some View {
        let activeTimerEndAt = settings.showsTimelinePlannedEnd
            ? activeFlowStore.activeTimerTimelineEndAt(now: now)
            : nil
        let range = FlowTimelineRange(
            date: now,
            segments: snapshot.segments,
            breaks: snapshot.breaks,
            activeTimerEndAt: activeTimerEndAt,
            calendar: calendar
        )
        let activeSeriesID = snapshot.breaks.first(where: \.isActive)?.seriesID
            ?? snapshot.sessionGroups.first(where: \.isActive)?.segments.first?.seriesID

        return VStack(alignment: .leading, spacing: 7) {
            Text(String(localized: "今日のタイムライン"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                        .frame(height: 14)

                    ForEach(snapshot.seriesSpans) { span in
                        timelineCapsule(
                            start: span.startedAt,
                            end: span.id == activeSeriesID
                                ? (activeTimerEndAt ?? span.endedAt)
                                : span.endedAt,
                            range: range,
                            width: proxy.size.width,
                            color: Color.secondary.opacity(0.42),
                            height: 14
                        )
                    }

                    ForEach(snapshot.sessionGroups) { group in
                        timelineSessionGroup(
                            group,
                            range: range,
                            width: proxy.size.width,
                            height: 14,
                            activeTimerEndAt: activeTimerEndAt
                        )
                    }
                }
                .frame(
                    width: proxy.size.width,
                    height: proxy.size.height,
                    alignment: .leading
                )
                .contentShape(Rectangle())
                .gesture(
                    SpatialTapGesture()
                        .onEnded { value in
                            guard let hit = timelineHit(
                                at: value.location.x,
                                range: range,
                                width: proxy.size.width
                            ) else { return }
                            selectedAnchorX = hit.anchorFraction
                            selectedTimelineItem = hit.selection
                        }
                )
                .popover(
                    isPresented: timelinePopoverBinding,
                    attachmentAnchor: .point(UnitPoint(x: selectedAnchorX, y: 0.5)),
                    arrowEdge: .bottom
                ) {
                    timelinePopover
                        .presentationCompactAdaptation(.popover)
                }
            }
            .frame(height: 44)

            HStack {
                ForEach(range.labelDates(calendar: calendar), id: \.self) { date in
                    Text(date, format: .dateTime.hour(.twoDigits(amPM: .omitted)))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    if date != range.labelDates(calendar: calendar).last {
                        Spacer()
                    }
                }
            }
        }
        .animation(
            reduceMotion ? nil : .easeInOut(duration: 0.38),
            value: timelineAnimationDates(range: range, activeTimerEndAt: activeTimerEndAt)
        )
    }

    private func timelineCapsule(
        start: Date,
        end: Date,
        range: FlowTimelineRange,
        width: CGFloat,
        color: Color,
        height: CGFloat
    ) -> some View {
        let startX = width * range.fraction(for: start)
        let endX = width * range.fraction(for: end)
        return Capsule()
            .fill(color)
            .frame(width: max(endX - startX, 4), height: height)
            .offset(x: startX)
    }

    private func timelineSessionGroup(
        _ group: FlowDashboardSessionGroup,
        range: FlowTimelineRange,
        width: CGFloat,
        height: CGFloat,
        activeTimerEndAt: Date?
    ) -> some View {
        let startX = width * range.fraction(for: group.startedAt)
        let displayedEndAt = group.isActive
            ? (activeTimerEndAt ?? group.endedAt)
            : group.endedAt
        let endX = width * range.fraction(for: displayedEndAt)
        let groupWidth = max(endX - startX, 4)
        let groupDuration = max(1, displayedEndAt.timeIntervalSince(group.startedAt))

        return ZStack(alignment: .leading) {
            ForEach(group.segments) { segment in
                let segmentStart = max(0, segment.startedAt.timeIntervalSince(group.startedAt))
                let segmentDuration = max(1, segment.endedAt.timeIntervalSince(segment.startedAt))

                Rectangle()
                    .fill(Color(hex: segment.colorHex))
                    .frame(
                        width: max(1, groupWidth * segmentDuration / groupDuration),
                        height: height
                    )
                    .offset(x: groupWidth * segmentStart / groupDuration)
            }
        }
        .frame(width: groupWidth, height: height, alignment: .leading)
        .background {
            if group.isActive && activeTimerEndAt != nil {
                Color(hex: group.segments.first?.colorHex ?? "#8E8E93")
                    .opacity(0.2)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: height / 2))
        .shadow(
            color: Color(hex: group.segments.first?.colorHex ?? "#8E8E93")
                .opacity(group.isActive ? 0.55 : 0.40),
            radius: group.isActive ? 5 : 4
        )
        .offset(x: startX)
    }

    private func timelineAnimationDates(
        range: FlowTimelineRange,
        activeTimerEndAt: Date?
    ) -> [Date] {
        [range.start, range.end] + (activeTimerEndAt.map { [$0] } ?? [])
    }

    private var timelinePopoverBinding: Binding<Bool> {
        Binding(
            get: { selectedTimelineItem != nil },
            set: { isPresented in
                if !isPresented {
                    selectedTimelineItem = nil
                }
            }
        )
    }

    @ViewBuilder
    private var timelinePopover: some View {
        switch selectedTimelineItem {
        case .segment(let segment):
            IOSFlowTimelineSegmentPopover(
                segment: segment,
                onOpenHistory: segment.isActive ? nil : {
                    openHistory(afterDismissing: .segment(segment))
                }
            )
        case .flowBreak(let flowBreak):
            IOSFlowTimelineBreakPopover(flowBreak: flowBreak) {
                openHistory(afterDismissing: .flowBreak(flowBreak))
            }
        case nil:
            EmptyView()
        }
    }

    private func openHistory(afterDismissing selection: IOSFlowTimelineSelection) {
        selectedTimelineItem = nil
        historyOpenTask?.cancel()
        historyOpenTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled, isVisible else { return }
            onOpenHistory(selection)
        }
    }

    private func timelineHit(
        at x: CGFloat,
        range: FlowTimelineRange,
        width: CGFloat
    ) -> IOSFlowTimelineHitCandidate? {
        guard width > 0 else { return nil }

        let segmentCandidates = snapshot.segments.compactMap { segment -> IOSFlowTimelineHitCandidate? in
            return hitCandidate(
                selection: .segment(segment),
                start: segment.startedAt,
                end: segment.endedAt,
                x: x,
                range: range,
                width: width
            )
        }
        let breakCandidates = snapshot.breaks.compactMap { flowBreak -> IOSFlowTimelineHitCandidate? in
            guard !flowBreak.isActive else { return nil }
            return hitCandidate(
                selection: .flowBreak(flowBreak),
                start: flowBreak.startedAt,
                end: flowBreak.endedAt,
                x: x,
                range: range,
                width: width
            )
        }
        let candidates = segmentCandidates + breakCandidates
        let directHits = candidates.filter(\.containsVisibleInterval)
        return (directHits.isEmpty ? candidates : directHits)
            .min { $0.distanceFromCenter < $1.distanceFromCenter }
    }

    private func hitCandidate(
        selection: IOSFlowTimelineSelection,
        start: Date,
        end: Date,
        x: CGFloat,
        range: FlowTimelineRange,
        width: CGFloat
    ) -> IOSFlowTimelineHitCandidate? {
        let startX = width * range.fraction(for: start)
        let endX = width * range.fraction(for: end)
        let lowerBound = min(startX, endX)
        let upperBound = max(startX, endX)
        let center = lowerBound + ((upperBound - lowerBound) / 2)
        let distance = abs(x - center)
        let containsVisibleInterval = x >= lowerBound && x <= upperBound

        guard containsVisibleInterval || distance <= 22 else { return nil }
        return IOSFlowTimelineHitCandidate(
            selection: selection,
            anchorFraction: min(max(center / width, 0.04), 0.96),
            distanceFromCenter: distance,
            containsVisibleInterval: containsVisibleInterval
        )
    }
}

enum IOSFlowTimelineSelection {
    case segment(FlowDashboardSegment)
    case flowBreak(FlowDashboardBreak)
}

private struct IOSFlowTimelineHitCandidate {
    let selection: IOSFlowTimelineSelection
    let anchorFraction: CGFloat
    let distanceFromCenter: CGFloat
    let containsVisibleInterval: Bool
}
#endif

import Foundation

/// Deadlines for values that change without a persistence event. Presentation
/// owners decide whether they are visible before installing a deadline.
nonisolated enum AppRefreshSchedule {
    static func nextLogicalDay(after now: Date, calendar: Calendar, dayBoundary: AppDayBoundary) -> Date {
        let day = dayBoundary.day(containing: now, calendar: calendar)
        return dayBoundary.interval(for: day, calendar: calendar).end
    }

    static func nextFocusedMinute(after now: Date, timerState: FlowTimerState?) -> Date? {
        guard let state = timerState,
              state.phase == .focusing || state.phase == .awaitingExtensionDecision,
              state.actualFocusDurationSeconds == nil else { return nil }
        let anchor = state.startedAt.addingTimeInterval(TimeInterval(state.accumulatedPauseDurationSeconds))
        return nextMinute(after: now, anchor: anchor)
    }

    static func nextProjectionRefresh(
        after now: Date, timerState: FlowTimerState?, calendar: Calendar, dayBoundary: AppDayBoundary
    ) -> Date {
        let day = nextLogicalDay(after: now, calendar: calendar, dayBoundary: dayBoundary)
        let movingValue: Date?
        if let state = timerState, state.phase == .breakTime, let start = state.breakStartedAt {
            movingValue = nextMinute(after: now, anchor: start)
        } else {
            movingValue = nextFocusedMinute(after: now, timerState: timerState)
        }
        return movingValue.map { min(day, $0) } ?? day
    }

    private static func nextMinute(after now: Date, anchor: Date) -> Date {
        let elapsedMinutes = max(0, now.timeIntervalSince(anchor) / 60).rounded(.down)
        return anchor.addingTimeInterval((elapsedMinutes + 1) * 60)
    }
}

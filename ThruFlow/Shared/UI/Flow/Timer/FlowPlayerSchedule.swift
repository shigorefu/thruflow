import SwiftUI

/// Keep clock updates inside the smallest view that needs the date.
nonisolated enum FlowPlayerSchedule: TimelineSchedule {
    case seconds(active: Bool)
    case suspended(revision: Date)
    case boundary(Date?, revision: Date)
    case appDay(AppDayBoundary, Calendar, revision: Date)

    enum RestartID: Hashable {
        case seconds(Bool)
        case suspended(Date)
        case boundary(Date?, Date)
        case appDay(Int, Calendar, Date)
    }

    /// A finite custom TimelineView sequence remains exhausted until its clock
    /// subtree is replaced. Restart only when cadence/boundaries change, keeping
    /// the running dial identity stable through mode transitions.
    var restartID: RestartID {
        switch self {
        case .seconds(let active): .seconds(active)
        case .suspended(let revision): .suspended(revision)
        case .boundary(let date, let revision): .boundary(date, revision)
        case .appDay(let boundary, let calendar, let revision):
            .appDay(boundary.hour, calendar, revision)
        }
    }

    func entries(from startDate: Date, mode: Mode) -> some Sequence<Date> {
        sequence(first: startDate) { date in
            switch self {
            case .suspended:
                return nil
            case .seconds(let active):
                return active ? date.addingTimeInterval(1) : nil
            case .boundary(let deadline, _):
                return deadline.flatMap { $0 > date ? $0 : nil }
            case .appDay(let boundary, let calendar, _):
                let day = boundary.day(containing: date, calendar: calendar)
                let next = boundary.interval(for: day, calendar: calendar).end
                return next > date ? next : nil
            }
        }
    }

    @MainActor static func display(for state: FlowTimerState?, active: Bool = true) -> Self {
        guard active else { return .seconds(active: false) }
        guard let state else { return .seconds(active: false) }
        let changesWithTime = state.phase == .focusing || state.phase == .breakTime ||
            (state.phase == .paused && state.pausedAt == nil)
        return .seconds(active: changesWithTime)
    }

    @MainActor static func overtime(for state: FlowTimerState?, revision: Date, active: Bool = true) -> Self {
        guard active else { return .suspended(revision: revision) }
        return .boundary(state?.phase == .focusing ? state?.plannedEndAt : nil, revision: revision)
    }
}

/// Production Flow player chrome shared by the real player and onboarding.
/// The shell owns layout only; its callers own application state and actions.

nonisolated struct FlowPlayerTick {
    let date: Date
}

/// Restart a suspended/exhausted custom schedule without replacing player state.
struct FlowPlayerTimeline<Content: View>: View {
    let schedule: FlowPlayerSchedule
    let content: (FlowPlayerTick) -> Content

    init(
        _ schedule: FlowPlayerSchedule,
        @ViewBuilder content: @escaping (FlowPlayerTick) -> Content
    ) {
        self.schedule = schedule
        self.content = content
    }

    var body: some View {
        TimelineView(schedule) { tick in
            content(FlowPlayerTick(date: tick.date))
        }
        .id(schedule.restartID)
    }
}

/// Only the deadline observer should restart after Play, Pause or ±5.
/// Replacing the buttons as well would cancel their in-flight animations.
struct FlowTransportTimeline<Content: View>: View {
    let schedule: FlowPlayerSchedule
    let content: (FlowPlayerTick) -> Content
    @State private var boundary: (id: FlowPlayerSchedule.RestartID, date: Date)?

    init(_ schedule: FlowPlayerSchedule, @ViewBuilder content: @escaping (FlowPlayerTick) -> Content) {
        self.schedule = schedule
        self.content = content
    }

    var body: some View {
        let id = schedule.restartID
        let date = boundary.flatMap { $0.id == id ? $0.date : nil } ?? .now
        content(FlowPlayerTick(date: date))
            .background {
                if case .boundary(let deadline?, _) = schedule {
                    FlowPlayerTimeline(schedule) { tick in
                        Color.clear.onChange(of: tick.date, initial: true) { _, now in
                            if now >= deadline { boundary = (id, now) }
                        }
                    }
                }
            }
    }
}

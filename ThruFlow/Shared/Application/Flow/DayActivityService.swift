import Foundation
import SwiftData

/// An idle choice is local to a player. A running timer always wins, even
/// when it was started from another window or restored after relaunch.
struct TimerActivitySelection {
    var id: UUID?

    /// Both pickers change only the idle face. A timer may have started in
    /// another window while a picker was open.
    @discardableResult
    mutating func select(_ candidate: UUID?, activities: [DayActivity],
                         running: ActivityInterval?, flowRunning: Bool) -> Bool {
        guard !flowRunning, running == nil else { return false }
        if let candidate, !activities.contains(where: { $0.id == candidate }) { return false }
        id = candidate
        return true
    }

    func resolvedID(activities: [DayActivity], running: ActivityInterval?, flowRunning: Bool) -> UUID? {
        guard !flowRunning else { return nil }
        guard let candidate = running?.activityID ?? id,
              activities.contains(where: { $0.id == candidate }) else { return nil }
        return candidate
    }
}

@MainActor
enum DayActivityService {
    enum Failure: Error { case invalidName, activeFlow, invalidTime }

    static func seed(in context: ModelContext) throws {
        guard try context.fetchCount(FetchDescriptor<DayActivity>()) == 0 else { return }
        context.insert(DayActivity(name: String(localized: "睡眠"), symbol: "bed.double.fill"))
        context.insert(DayActivity(name: String(localized: "食事"), symbol: "fork.knife"))
        context.insert(DayActivity(name: String(localized: "娯楽"), symbol: "gamecontroller.fill"))
        try commit(context)
    }

    @discardableResult
    static func create(name: String, symbol: String, areaID: UUID?, in context: ModelContext) throws -> UUID {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw Failure.invalidName }
        let activity = DayActivity(name: clean, symbol: symbol, areaID: areaID)
        context.insert(activity)
        try commit(context)
        return activity.id
    }

    /// Reject a second tap or stale window command before touching a newer interval.
    static func performTimerAction(_ activity: DayActivity, displayedIntervalID: UUID?,
                                   in context: ModelContext, flowRunning: Bool, at time: Date = .now) throws {
        guard !flowRunning else { throw Failure.activeFlow }
        let open = try context.fetch(FetchDescriptor<ActivityInterval>(predicate: #Predicate { $0.endedAt == nil }))
        guard open.count <= 1, displayedIntervalID == open.first?.id,
              open.first == nil || open.first?.activityID == activity.id else { return }
        try switchTo(displayedIntervalID == nil ? activity : nil, in: context, flowRunning: false, at: time)
    }

    private static func commit(_ context: ModelContext) throws {
        do { try context.save() }
        catch { context.rollback(); throw error }
    }

    /// The caller saves these changes together with the new Flow or interval.
    @discardableResult
    static func closeOpen(in context: ModelContext, at time: Date) throws -> Bool {
        guard context.container.schema.entitiesByName["ActivityInterval"] != nil else { return false }
        let active = try context.fetch(FetchDescriptor<ActivityInterval>(predicate: #Predicate { $0.endedAt == nil }))
        guard active.allSatisfy({ $0.startedAt <= time }) else { throw Failure.invalidTime }
        for interval in active { interval.endedAt = time }
        return !active.isEmpty
    }

    static func switchTo(_ activity: DayActivity?, in context: ModelContext,
                         flowRunning: Bool, at time: Date = .now) throws {
        guard activity == nil || !flowRunning else { throw Failure.activeFlow }
        let previous = try closeOpen(in: context, at: time)
        if let activity { context.insert(ActivityInterval(activity: activity, at: time)) }
        guard previous || activity != nil else { return }
        try commit(context)
        TimerFeedback.play(activity == nil ? .stop : previous ? .change : .start)
    }

    /// A panel can switch activities directly, but only from the interval it displayed.
    static func performPanelAction(_ target: DayActivity?, displayedIntervalID: UUID?,
                                   in context: ModelContext, flowRunning: Bool, at time: Date = .now) throws {
        let open = try context.fetch(FetchDescriptor<ActivityInterval>(predicate: #Predicate { $0.endedAt == nil }))
        guard open.count <= 1, open.first?.id == displayedIntervalID,
              open.first?.activityID != target?.id else { return }
        try switchTo(target, in: context, flowRunning: flowRunning, at: time)
    }
}

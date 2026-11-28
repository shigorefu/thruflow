import Foundation
import SwiftData
import Testing
@testable import ThruFlow

@MainActor
struct AppRefreshScheduleTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000.25)

    @Test func movingFocusUsesAnchoredMinutesAndPauseHasNoLiveDeadline() {
        let engine = FlowTimerEngine()
        let state = engine.start(mode: .twentyFiveFive, now: start)
        #expect(AppRefreshSchedule.nextFocusedMinute(after: start.addingTimeInterval(59.9), timerState: state) == start.addingTimeInterval(60))
        #expect(AppRefreshSchedule.nextFocusedMinute(after: start.addingTimeInterval(60), timerState: state) == start.addingTimeInterval(120))
        let paused = engine.pause(state, now: start.addingTimeInterval(20))
        #expect(AppRefreshSchedule.nextFocusedMinute(after: start.addingTimeInterval(25), timerState: paused) == nil)
        let resumed = engine.resume(paused, now: start.addingTimeInterval(50))
        #expect(AppRefreshSchedule.nextFocusedMinute(after: start.addingTimeInterval(50), timerState: resumed) == start.addingTimeInterval(90))
        #expect(AppRefreshSchedule.nextFocusedMinute(after: start, timerState: nil) == nil)
    }

    @Test func logicalDayDeadlineFollowsDSTAndIsStrictlyFuture() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let boundary = AppDayBoundary(hour: 3)
        let day = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 3)))
        let next = AppRefreshSchedule.nextLogicalDay(after: day, calendar: calendar, dayBoundary: boundary)
        #expect(next.timeIntervalSince(day) == 23 * 3_600)
        #expect(AppRefreshSchedule.nextLogicalDay(after: next, calendar: calendar, dayBoundary: boundary) > next)
        #expect(AppRefreshSchedule.nextLogicalDay(after: next.addingTimeInterval(-0.1), calendar: calendar, dayBoundary: boundary) == next)
    }

    @Test func restProjectionAdvancesOnlyAtMinutesAndPausedRestWaitsForDay() {
        let engine = FlowTimerEngine()
        let rest = engine.startBreak(engine.start(mode: .twentyFiveFive, now: start), now: start.addingTimeInterval(1_500))
        let now = rest.breakStartedAt!.addingTimeInterval(20)
        let calendar = Calendar(identifier: .gregorian)
        #expect(AppRefreshSchedule.nextProjectionRefresh(after: now, timerState: rest, calendar: calendar, dayBoundary: .midnight) == rest.breakStartedAt!.addingTimeInterval(60))
        let paused = engine.pause(rest, now: now)
        #expect(AppRefreshSchedule.nextProjectionRefresh(after: now, timerState: paused, calendar: calendar, dayBoundary: .midnight) == AppRefreshSchedule.nextLogicalDay(after: now, calendar: calendar, dayBoundary: .midnight))
    }

    @Test func entityScopeExcludesUnrelatedLocalSavesAndKeepsUnknownEvents() throws {
        let schema = AppModelContainerFactory.schema
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let area = Area(name: "Fixture", type: .neutral)
        let task = Todo(title: "Read", area: area)
        let session = FlowSession(area: area, mode: .twentyFiveFive, startedAt: start,
            plannedEndAt: start.addingTimeInterval(1_500), plannedFocusDurationSeconds: 1_500,
            plannedBreakDurationSeconds: 300)
        container.mainContext.insert(area)
        container.mainContext.insert(task)
        container.mainContext.insert(session)
        try container.mainContext.save()
        let todo = task.persistentModelID
        let flow = session.persistentModelID
        let taskSave = Notification(name: ModelContext.didSave, userInfo: [ModelContext.NotificationKey.updatedIdentifiers.rawValue: [todo]])
        #expect(!PersistenceChangeScope.affects(taskSave, entities: ["FlowSession"]))
        let flowSave = Notification(name: ModelContext.didSave, userInfo: [ModelContext.NotificationKey.insertedIdentifiers.rawValue: Set([flow])])
        #expect(PersistenceChangeScope.affects(flowSave, entities: ["FlowSession"]))
        #expect(PersistenceChangeScope.affects(Notification(name: ModelContext.didSave), entities: ["FlowSession"]))
        let otherConfiguration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let otherContainer = try ModelContainer(for: schema, configurations: [otherConfiguration])
        let foreignSave = Notification(name: ModelContext.didSave, object: otherContainer.mainContext,
            userInfo: [ModelContext.NotificationKey.updatedIdentifiers.rawValue: [flow]])
        #expect(!PersistenceChangeScope.affects(foreignSave, entities: ["FlowSession"], container: container))
    }

    @Test func remindersWakeOnlyToRefillAnOverflowingQueueAfterSafetyWindow() {
        let requests = (0..<61).map { index in
            TaskReminderRequest(taskID: UUID(), title: "Task", body: "", fireDate: start.addingTimeInterval(Double(index + 1) * 60))
        }
        #expect(TaskReminderRefill.nextDeadline(requests: Array(requests.prefix(60)), capacity: 60) == nil)
        #expect(TaskReminderRefill.nextDeadline(requests: requests, capacity: 60) == start.addingTimeInterval(91))
        #expect(TaskReminderRefill.nextDeadline(requests: requests, capacity: 0) == nil)
    }
}

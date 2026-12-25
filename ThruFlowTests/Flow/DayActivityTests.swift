import Foundation
import SwiftData
import Testing
@testable import ThruFlow

#if THRUFLOW_LOCAL_BETA
@MainActor
struct DayActivityTests {
    @Test func pickerIsIdleUntilPlayAndStaleActionsCannotStopAnotherInterval() throws {
        let container = AppModelContainerFactory.make()
        let context = container.mainContext
        try DayActivityService.seed(in: context)
        let id = try DayActivityService.create(name: "Evening walk", symbol: "figure.walk", areaID: nil, in: context)
        let choices = try context.fetch(FetchDescriptor<DayActivity>())
        let walk = try #require(choices.first { $0.id == id })
        let sleep = try #require(choices.first { $0.symbol == "bed.double.fill" })
        var choice = TimerActivitySelection()
        #expect(choice.resolvedID(activities: choices, running: nil, flowRunning: false) == nil)
        choice.id = id
        #expect(choice.resolvedID(activities: choices, running: nil, flowRunning: false) == id)
        #expect(choice.resolvedID(activities: [], running: nil, flowRunning: false) == nil)
        #expect(choice.resolvedID(activities: choices, running: nil, flowRunning: true) == nil)
        #expect(try context.fetchCount(FetchDescriptor<ActivityInterval>()) == 0)
        let now = Date.now
        try DayActivityService.performTimerAction(walk, displayedIntervalID: nil, in: context, flowRunning: false, at: now)
        try DayActivityService.performTimerAction(walk, displayedIntervalID: nil, in: context, flowRunning: false, at: now)
        let original = try #require(context.fetch(FetchDescriptor<ActivityInterval>()).first)
        #expect(try context.fetchCount(FetchDescriptor<ActivityInterval>()) == 1)
        try DayActivityService.switchTo(sleep, in: context, flowRunning: false, at: now.addingTimeInterval(2))
        try DayActivityService.performTimerAction(walk, displayedIntervalID: original.id,
                                                in: context, flowRunning: false, at: now.addingTimeInterval(3))
        let open = FetchDescriptor<ActivityInterval>(predicate: #Predicate { $0.endedAt == nil })
        let current = try #require(context.fetch(open).first)
        #expect(choice.resolvedID(activities: choices, running: current, flowRunning: false) == sleep.id)
        try DayActivityService.performTimerAction(sleep, displayedIntervalID: current.id,
                                                in: context, flowRunning: false, at: now.addingTimeInterval(4))
        #expect(try context.fetchCount(open) == 0)
        #expect(try context.fetchCount(FetchDescriptor<FlowSession>()) == 0)
    }

    @Test func endlessIntervalsSurviveRelaunchAndDoNotEarnFocus() throws {
        let container = AppModelContainerFactory.make()
        let context = container.mainContext
        try DayActivityService.seed(in: context)
        try DayActivityService.seed(in: context)
        let activities = try context.fetch(FetchDescriptor<DayActivity>())
        #expect(activities.count == 3)
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let next = start.addingTimeInterval(90_000)
        try DayActivityService.switchTo(activities[0], in: context, flowRunning: false, at: start)
        #expect(throws: DayActivityService.Failure.activeFlow) {
            try DayActivityService.switchTo(activities[1], in: context, flowRunning: true, at: next)
        }
        #expect(throws: DayActivityService.Failure.invalidTime) {
            try DayActivityService.switchTo(nil, in: context, flowRunning: false, at: start.addingTimeInterval(-1))
        }
        try DayActivityService.switchTo(activities[1], in: context, flowRunning: false, at: next)
        let restored = ModelContext(container)
        let entries = try restored.fetch(FetchDescriptor<ActivityInterval>(sortBy: [SortDescriptor(\.startedAt)]))
        #expect(entries.count == 2)
        #expect(entries.first?.startedAt == start)
        #expect(entries.first?.endedAt == next)
        #expect(entries.last?.startedAt == next)
        #expect(entries.last?.endedAt == nil)
        #expect(try restored.fetchCount(FetchDescriptor<FlowSession>()) == 0)
        #expect(throws: AppDataResetError.activeFlowExists) {
            try AppDataResetService().reset(modelContext: restored)
        }
        try DayActivityService.switchTo(nil, in: restored, flowRunning: false, at: next.addingTimeInterval(10))
        try AppDataResetService().reset(modelContext: restored)
        #expect(try restored.fetchCount(FetchDescriptor<ActivityInterval>()) == 0)
        #expect(try restored.fetchCount(FetchDescriptor<DayActivity>()) == 0)
    }

    @Test func startingExistingFlowClosesActivityAtSameTimestamp() throws {
        let container = AppModelContainerFactory.make()
        let context = container.mainContext
        let area = Area(name: "A", type: .neutral)
        context.insert(area)
        try DayActivityService.create(name: " Walk ", symbol: "figure.walk", areaID: area.id, in: context)
        let activity = try #require(context.fetch(FetchDescriptor<DayActivity>()).first)
        #expect(activity.name == "Walk" && activity.areaID == area.id)
        let now = Date.now
        try DayActivityService.switchTo(activity, in: context, flowRunning: false, at: now.addingTimeInterval(-3600))
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let flow = ActiveFlowStore(defaults: defaults, notifications: ScreenshotFlowNotificationService())
        flow.start(area: area, todo: nil, modelContext: context, now: now)
        #expect(flow.activeSession?.startedAt == now)
        let second = ModelContext(container)
        #expect(try second.fetch(FetchDescriptor<ActivityInterval>()).first?.endedAt == now)
        #expect(try second.fetchCount(FetchDescriptor<FlowSession>()) == 1)
    }
}
#endif

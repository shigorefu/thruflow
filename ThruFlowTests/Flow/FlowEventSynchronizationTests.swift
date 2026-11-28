import Foundation
import SwiftData
import Testing
@testable import ThruFlow

@MainActor
struct FlowEventSynchronizationTests {
    @Test func localSaveAdoptsRuntimeAfterForegroundSynchronizationEnds() async throws {
        let schema = AppModelContainerFactory.schema
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext
        let start = Date.now
        let area = Area(name: "Reading", type: .neutral)
        let session = FlowSession(area: area, mode: .twentyFiveFive,
            startedAt: start, plannedEndAt: start.addingTimeInterval(1_500),
            plannedFocusDurationSeconds: 1_500, plannedBreakDurationSeconds: 300)
        context.insert(area)
        context.insert(session)
        try context.save()
        let suite = "FlowEventSynchronizationTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ActiveFlowStore(defaults: defaults, notifications: ScreenshotFlowNotificationService())
        store.beginSynchronization(modelContext: context, now: start)
        store.endSynchronization()
        let writer = ModelContext(container)
        let stored = try #require(writer.fetch(FetchDescriptor<FlowSession>()).first)
        let pausedAt = start.addingTimeInterval(120)
        let paused = FlowTimerEngine().pause(try #require(stored.reconstructableTimerState), now: pausedAt)
        stored.apply(timerState: paused, now: pausedAt)
        try writer.save()
        for _ in 0..<100 where store.phase != .paused {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(store.timerState?.pausedAt == pausedAt)
        stored.complete(now: start.addingTimeInterval(180))
        try writer.save()
        for _ in 0..<100 where store.timerState != nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(store.activeSession == nil)
        #expect(store.timerState == nil)
    }
}

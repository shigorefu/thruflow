import Foundation
import SwiftData
import Testing
@testable import ThruFlow

@MainActor
struct FlowModePersistenceTests {
    @Test func modeUpdatesDisplayBeforePersistingAndCoalescesRapidSelections() throws {
        let fixture = try Fixture()
        let store = fixture.store
        let session = try #require(store.activeSession)
        let revision = session.runtimeRevision
        store.selectMode(.sprint, modelContext: fixture.context, now: fixture.now)
        #expect(store.timerState?.mode == .sprint)
        #expect(session.mode == .twentyFiveFive)
        #expect(fixture.defaults.string(forKey: "flow.selectedMode") == FlowMode.twentyFiveFive.rawValue)
        store.selectMode(.fiftyTen, modelContext: fixture.context, now: fixture.now)
        #expect(store.timerState?.plannedFocusDurationSeconds == 3000)
        #expect(session.runtimeRevision == revision)
        #expect(store.flushPendingModeChange())
        #expect(session.mode == .fiftyTen)
        #expect(session.runtimeRevision == revision + 1)
        #expect(fixture.defaults.string(forKey: "flow.selectedMode") == FlowMode.fiftyTen.rawValue)
        #expect(store.flushPendingModeChange())
        #expect(session.runtimeRevision == revision + 1)
    }

    @Test func pausePersistsSelectedDurationBeforeChangingPhase() throws {
        let fixture = try Fixture()
        fixture.store.selectMode(.fiftyTen, modelContext: fixture.context, now: fixture.now)
        fixture.store.pause(modelContext: fixture.context, now: fixture.now.addingTimeInterval(10))
        let session = try #require(fixture.store.activeSession)
        #expect(session.mode == .fiftyTen)
        #expect(session.phase == .paused)
        #expect(session.plannedFocusDurationSeconds == 3000)
        #expect(fixture.store.flushPendingModeChange())
        #expect(session.phase == .paused)
    }

    @Test func stopCannotBeOverwrittenByPendingMode() throws {
        let fixture = try Fixture()
        fixture.store.selectMode(.sprint, modelContext: fixture.context, now: fixture.now)
        fixture.store.stop(modelContext: fixture.context, now: fixture.now.addingTimeInterval(120))
        let session = try #require(fixture.store.activeSession)
        #expect(session.phase == .awaitingResult)
        #expect(session.mode == .sprint)
        #expect(fixture.store.flushPendingModeChange())
        #expect(session.phase == .awaitingResult)
    }

    @Test func leavingForegroundFlushesModeAndSettings() throws {
        let fixture = try Fixture()
        fixture.store.selectMode(.fiftyTen, modelContext: fixture.context, now: fixture.now)
        fixture.store.endSynchronization()
        #expect(fixture.store.activeSession?.mode == .fiftyTen)
        #expect(fixture.defaults.string(forKey: "flow.selectedMode") == FlowMode.fiftyTen.rawValue)
    }

    @Test func resetCancelsIdlePendingSelection() throws {
        let fixture = try Fixture(start: false)
        fixture.store.selectMode(.fiftyTen, modelContext: fixture.context, now: fixture.now)
        fixture.store.resetAfterApplicationDataReset()
        #expect(fixture.store.flushPendingModeChange())
        #expect(fixture.store.selectedMode == .twentyFiveFive)
        #expect(fixture.defaults.string(forKey: "flow.selectedMode") == FlowMode.twentyFiveFive.rawValue)
        #expect(fixture.store.timerState == nil)
    }

    @Test func deletedSessionIsNotRevivedByPendingMode() throws {
        let fixture = try Fixture()
        let session = try #require(fixture.store.activeSession)
        fixture.store.selectMode(.sprint, modelContext: fixture.context, now: fixture.now)
        fixture.context.delete(session)
        #expect(!fixture.store.flushPendingModeChange())
        #expect(fixture.store.timerState == nil)
        #expect(fixture.store.activeSession == nil)
    }

    @Test func newerSessionRuntimeWinsOverPendingMode() throws {
        let fixture = try Fixture()
        let session = try #require(fixture.store.activeSession)
        let durable = try #require(fixture.store.timerState)
        fixture.store.selectMode(.sprint, modelContext: fixture.context, now: fixture.now)
        let externalState = FlowTimerEngine().pause(durable, now: fixture.now.addingTimeInterval(5))
        session.apply(timerState: externalState, now: fixture.now.addingTimeInterval(5))
        let externalVersion = session.runtimeVersion
        #expect(!fixture.store.flushPendingModeChange())
        #expect(fixture.store.timerState == externalState)
        #expect(fixture.store.selectedMode == .twentyFiveFive)
        #expect(session.runtimeVersion == externalVersion)
    }

    @Test func failedModeCommitRestoresDurableStateAndKeepsUnrelatedEdits() throws {
        let fixture = try Fixture(saveModeChange: { _ in throw CocoaError(.fileWriteUnknown) })
        let session = try #require(fixture.store.activeSession)
        let originalState = fixture.store.timerState
        let originalVersion = session.runtimeVersion
        fixture.area.name = "Unrelated unsaved edit"
        fixture.store.selectMode(.sprint, modelContext: fixture.context, now: fixture.now)
        fixture.store.selectMode(.fiftyTen, modelContext: fixture.context, now: fixture.now)
        #expect(!fixture.store.flushPendingModeChange())
        #expect(fixture.store.timerState == originalState)
        #expect(fixture.store.selectedMode == .twentyFiveFive)
        #expect(session.mode == .twentyFiveFive)
        #expect(session.runtimeVersion == originalVersion)
        #expect(fixture.defaults.string(forKey: "flow.selectedMode") == FlowMode.twentyFiveFive.rawValue)
        #expect(fixture.area.name == "Unrelated unsaved edit")
    }

    @Test func cleanModeSaveReusesDashboardRevisionButLaterHistoryEditInvalidates() throws {
        let fixture = try Fixture()
        let store = fixture.store
        let session = try #require(store.activeSession)
        let baseline = session.updatedAt
        let capture = ModeSaveCapture()
        let token = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: fixture.context, queue: nil) {
            capture.append(FlowModeOnlySaveScope.shared.contains($0))
        }
        defer { NotificationCenter.default.removeObserver(token) }
        store.selectMode(.sprint, modelContext: fixture.context, now: fixture.now.addingTimeInterval(10))
        store.selectMode(.fiftyTen, modelContext: fixture.context, now: fixture.now.addingTimeInterval(20))
        #expect(store.activeTimerTimelineEndAt(now: fixture.now) == fixture.now.addingTimeInterval(3000))
        #expect(store.flushPendingModeChange())
        #expect(capture.values == [true])
        #expect(store.dashboardDataUpdatedAt(for: session) == baseline)

        session.updatedAt = fixture.now.addingTimeInterval(30)
        session.actualFocusDurationSeconds = 120
        try fixture.context.save()
        #expect(capture.values == [true, false])
        #expect(store.dashboardDataUpdatedAt(for: session) == session.updatedAt)
    }

    @Test func dirtyModeSaveAndMixedSaveKeepDashboardInvalidation() throws {
        let fixture = try Fixture()
        let session = try #require(fixture.store.activeSession)
        let capture = ModeSaveCapture()
        let token = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: fixture.context, queue: nil) {
            capture.append(FlowModeOnlySaveScope.shared.contains($0))
        }
        defer { NotificationCenter.default.removeObserver(token) }
        fixture.store.selectMode(.sprint, modelContext: fixture.context, now: fixture.now.addingTimeInterval(10))
        // An edit made during the coalescing interval must not be hidden.
        fixture.area.name = "Edited during pending mode"
        #expect(fixture.store.flushPendingModeChange())
        #expect(capture.values == [false])
        #expect(fixture.store.dashboardDataUpdatedAt(for: session) == session.updatedAt)
    }

    @Test func modeOnlyClassifierRejectsUnknownForeignAndMixedNotifications() throws {
        let fixture = try Fixture()
        let session = try #require(fixture.store.activeSession)
        let identifiers = ModelContext.NotificationKey.updatedIdentifiers.rawValue
        let mode = Notification(name: ModelContext.didSave, object: fixture.context,
                                userInfo: [identifiers: [session.persistentModelID]])
        #expect(!FlowModeOnlySaveScope.shared.contains(mode))
        FlowModeOnlySaveScope.shared.saving(context: fixture.context, session: session.persistentModelID) {
            #expect(FlowModeOnlySaveScope.shared.contains(mode))
            #expect(!FlowModeOnlySaveScope.shared.contains(Notification(name: ModelContext.didSave, object: fixture.context)))
            #expect(!FlowModeOnlySaveScope.shared.contains(Notification(name: ModelContext.didSave, object: NSObject(), userInfo: mode.userInfo)))
            #expect(!FlowModeOnlySaveScope.shared.contains(Notification(name: ModelContext.didSave, object: fixture.context,
                userInfo: [identifiers: [session.persistentModelID, fixture.area.persistentModelID]])))
            #expect(!FlowModeOnlySaveScope.shared.contains(Notification(name: ModelContext.didSave, object: fixture.context,
                userInfo: [identifiers: [session.persistentModelID], ModelContext.NotificationKey.deletedIdentifiers.rawValue: [fixture.area.persistentModelID]])))
        }
        #expect(!FlowModeOnlySaveScope.shared.contains(mode))
    }

    @Test func normalizedSessionDatesRemainStableWhenModeSaveReordersQuery() throws {
        let fixture = try Fixture()
        let session = try #require(fixture.store.activeSession)
        let later = FlowSession(area: fixture.area, mode: .twentyFiveFive, startedAt: fixture.now.addingTimeInterval(-3600), plannedEndAt: fixture.now, plannedFocusDurationSeconds: 1500, plannedBreakDurationSeconds: 300)
        later.updatedAt = fixture.now.addingTimeInterval(5)
        fixture.context.insert(later)
        try fixture.context.save()
        let before = [later, session].map { fixture.store.dashboardDataUpdatedAt(for: $0) }.max()
        fixture.store.selectMode(.sprint, modelContext: fixture.context, now: fixture.now.addingTimeInterval(10))
        #expect(fixture.store.flushPendingModeChange())
        let after = [session, later].map { fixture.store.dashboardDataUpdatedAt(for: $0) }.max()
        #expect(before == after)
    }

    @MainActor
    private final class Fixture {
        let container: ModelContainer
        let defaults: UserDefaults
        let store: ActiveFlowStore
        let area: Area
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let suite = "FlowModePersistenceTests.\(UUID())"
        var context: ModelContext { container.mainContext }

        init(start: Bool = true, saveModeChange: @escaping @MainActor (ModelContext) throws -> Void = { try $0.save() }) throws {
            let schema = Schema([Area.self, Project.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
            container = try ModelContainer(for: schema, configurations: [
                ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
            ])
            defaults = try #require(UserDefaults(suiteName: suite))
            store = ActiveFlowStore(defaults: defaults, notifications: SilentNotifications(), saveModeChange: saveModeChange)
            area = Area(name: "Study", type: .neutral)
            context.insert(area)
            try context.save()
            if start { store.start(area: area, todo: nil, modelContext: context, now: now) }
        }
    }

    @MainActor
    private final class SilentNotifications: FlowNotificationService {
        func requestAuthorizationIfNeeded() {}
        func scheduleFocusFinished(mode: FlowMode, focusedSeconds: Int, fireDate: Date) {}
        func scheduleBreakFinished(fireDate: Date) {}
        func scheduleRunningTooLong(phase: FlowNotificationPhase, fireDate: Date) {}
        func cancelPendingFlowNotifications() {}
        func clearBadge() {}
    }
}

private nonisolated final class ModeSaveCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var captured: [Bool] = []
    func append(_ value: Bool) {
        lock.lock()
        defer { lock.unlock() }
        captured.append(value)
    }
    var values: [Bool] {
        lock.lock()
        defer { lock.unlock() }
        return captured
    }
}

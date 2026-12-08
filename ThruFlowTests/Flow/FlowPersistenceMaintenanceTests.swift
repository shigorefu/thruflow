import CoreData
import Foundation
import SwiftData
import Testing
@testable import ThruFlow

@MainActor
struct FlowPersistenceMaintenanceTests {
    @Test func blockedMaintenanceDoesNotDelayRemotePauseOrCompletion() async throws {
        let fixture = try Fixture()
        let context = fixture.container.mainContext
        let session = fixture.session(area: fixture.area)
        context.insert(session)
        try context.save()
        let gate = MaintenanceGate(blockFirst: true)
        let store = fixture.store(gate: gate)
        defer { Task { await gate.release() } }
        store.beginSynchronization(modelContext: context, now: fixture.now)
        store.endSynchronization()
        #expect(await waitForPasses(1, gate: gate))

        let writer = ModelContext(fixture.container)
        let remote = try #require(writer.fetch(FetchDescriptor<FlowSession>()).first)
        let pausedAt = fixture.now.addingTimeInterval(120)
        remote.apply(timerState: FlowTimerEngine().pause(
            try #require(remote.reconstructableTimerState), now: pausedAt
        ), now: pausedAt)
        try writer.save()
        let clock = ContinuousClock()
        let pauseRequestedAt = clock.now
        fixture.center.post(name: .NSPersistentStoreRemoteChange, object: nil)
        #expect(await eventually { store.phase == .paused })
        let pauseResponse = pauseRequestedAt.duration(to: clock.now)
        print("Blocked maintenance remote pause response: \(pauseResponse)")
        #expect(pauseResponse < .seconds(1))
        #expect(store.timerState?.pausedAt == pausedAt)
        #expect(store.timerState?.startedAt == fixture.now)
        #expect(store.activeSession === session)
        #expect(await gate.passCount() == 1)

        remote.complete(now: pausedAt.addingTimeInterval(60))
        try writer.save()
        fixture.center.post(name: .NSPersistentStoreRemoteChange, object: nil)
        #expect(await eventually { store.timerState == nil })
        #expect(store.activeSession == nil)
        #expect(await gate.passCount() == 1)
        await gate.release()
        #expect(await waitForPasses(2, gate: gate))
    }

    @Test func eventsDuringBlockedPassProduceOneTrailingPassAndThenIdle() async throws {
        let fixture = try Fixture()
        let gate = MaintenanceGate(blockFirst: true)
        let store = fixture.store(gate: gate)
        defer { Task { await gate.release() } }
        store.beginSynchronization(modelContext: fixture.container.mainContext, now: fixture.now)
        #expect(await waitForPasses(1, gate: gate))
        for _ in 0..<3 {
            fixture.center.post(name: .NSPersistentStoreRemoteChange, object: nil)
        }
        // Let the delivery hop finish while the first pass remains blocked.
        try await Task.sleep(for: .milliseconds(80))
        #expect(await gate.passCount() == 1)
        await gate.release()
        #expect(await waitForPasses(2, gate: gate))
        try await Task.sleep(for: .milliseconds(100))
        #expect(await gate.passCount() == 2)
    }

    @Test func neutralLocalStartDoesNotRequestAnotherMaintenancePass() async throws {
        let fixture = try Fixture()
        let gate = MaintenanceGate(blockFirst: false)
        let store = fixture.store(gate: gate)
        let context = fixture.container.mainContext
        store.beginSynchronization(modelContext: context, now: fixture.now)
        #expect(await waitForPasses(1, gate: gate))
        try await Task.sleep(for: .milliseconds(60))
        store.start(area: fixture.area, todo: nil, modelContext: context, now: fixture.now)
        #expect(store.timerState?.startedAt == fixture.now)
        fixture.center.post(name: ModelContext.didSave, object: nil)
        try await Task.sleep(for: .milliseconds(100))
        #expect(await gate.passCount() == 1)
    }

    @Test func cleanLargeFixtureNeedsNoRepair() async throws {
        let fixture = try Fixture()
        let context = fixture.container.mainContext
        for index in 0..<1_024 {
            let todo = Todo(title: "Fixture \(index)", area: fixture.area)
            context.insert(todo)
        }
        try context.save()
        let changed = try await FlowPersistenceMaintenanceActor.run(container: fixture.container, now: fixture.now)
        #expect(!changed)
        let reader = ModelContext(fixture.container)
        #expect(try reader.fetchCount(FetchDescriptor<Todo>()) == 1_024)
        #expect(try reader.fetchCount(FetchDescriptor<FlowSession>()) == 0)
    }

    @Test func duplicateInboxAndOrphanRepairPreserveHistoryAndConverge() async throws {
        let fixture = try Fixture()
        let context = fixture.container.mainContext
        let duplicate = DefaultAreas.makeTaskInbox(now: fixture.now.addingTimeInterval(100))
        let reassigned = Todo(title: "Reassigned", area: duplicate)
        let orphan = Todo(title: "Orphan", area: fixture.area)
        let historical = fixture.session(area: fixture.area, todo: orphan)
        historical.complete(now: fixture.now.addingTimeInterval(60))
        orphan.area = nil
        context.insert(duplicate)
        context.insert(reassigned)
        context.insert(orphan)
        context.insert(historical)
        try context.save()
        let historyID = historical.id
        let orphanID = orphan.id
        let areaID = fixture.area.id
        let reassignedID = reassigned.id
        let canonicalID = fixture.inbox.id
        #expect(try await FlowPersistenceMaintenanceActor.run(container: fixture.container, now: fixture.now))
        let reader = ModelContext(fixture.container)
        let todos = try reader.fetch(FetchDescriptor<Todo>())
        #expect(todos.first { $0.id == orphanID }?.area?.id == areaID)
        #expect(todos.first { $0.id == reassignedID }?.area?.id == canonicalID)
        #expect(try reader.fetch(FetchDescriptor<FlowSession>()).map(\.id) == [historyID])
        #expect(!(try await FlowPersistenceMaintenanceActor.run(container: fixture.container, now: fixture.now)))
    }

    @Test func repairedRelationshipRebindsSelectionWithoutRuntimeRevisionChange() async throws {
        let fixture = try Fixture()
        let context = fixture.container.mainContext
        let duplicate = DefaultAreas.makeTaskInbox(now: fixture.now.addingTimeInterval(100))
        context.insert(duplicate)
        let session = fixture.session(area: duplicate)
        context.insert(session)
        try context.save()
        let version = session.runtimeVersion
        let store = ActiveFlowStore(defaults: fixture.defaults,
            notifications: ScreenshotFlowNotificationService(),
            persistenceNotificationCenter: fixture.center, maintenanceDelay: .milliseconds(10))
        store.beginSynchronization(modelContext: context, now: fixture.now)
        #expect(store.selectedAreaID == duplicate.id)
        #expect(await eventually(attempts: 400) { store.selectedAreaID == fixture.inbox.id })
        #expect(store.activeSession === session)
        #expect(store.activeSession?.runtimeVersion == version)
        #expect(store.timerState?.startedAt == fixture.now)
    }

    @Test func existingConnectorTombstoneWithoutHistoryRepairsItsStateAndTarget() async throws {
        let fixture = try Fixture()
        let context = fixture.container.mainContext
        let root = Todo(title: "Root", area: fixture.area)
        let duplicate = Todo(title: "Tombstone", area: fixture.area)
        let link = ExternalTaskLink(provider: .todoist, accountID: "fixture", taskID: "fixture-task",
            sourceID: "fixture-source", lastSyncedAt: fixture.now)
        root.externalTaskLinkRawValue = try link.encoded()
        var tombstoneLink = link
        tombstoneLink.supersededByTodoID = UUID()
        duplicate.externalTaskLinkRawValue = try tombstoneLink.encoded()
        context.insert(root)
        context.insert(duplicate)
        try context.save()
        #expect(try await FlowPersistenceMaintenanceActor.run(container: fixture.container, now: fixture.now))
        let reader = ModelContext(fixture.container)
        let rows = try reader.fetch(FetchDescriptor<Todo>())
        let repaired = try #require(rows.first { $0.id == duplicate.id })
        #expect(repaired.isDeleted)
        #expect(repaired.externalTaskLink?.supersededByTodoID == root.id)
        #expect(try reader.fetchCount(FetchDescriptor<FlowSession>()) == 0)
        #expect(!(try await FlowPersistenceMaintenanceActor.run(container: fixture.container, now: fixture.now)))
    }

    @Test func bootstrapCreatesOneInboxInEmptyStoreAndRepeatDoesNothing() throws {
        let container = try emptyContainer()
        let context = container.mainContext
        let now = Date(timeIntervalSince1970: 1_000)
        let inbox = try #require(try DefaultAreas.bootstrapIfNoActiveArea(modelContext: context, now: now))
        #expect(inbox.systemRole == .taskInbox)
        #expect(inbox.createdAt == now)
        #expect(!inbox.isArchived)
        #expect(try DefaultAreas.bootstrapIfNoActiveArea(modelContext: context, now: now) == nil)
        #expect(try context.fetch(FetchDescriptor<Area>()).map(\.id) == [inbox.id])
    }

    @Test func bootstrapPreservesArchivedAreasAndCreatesUsableInbox() throws {
        let container = try emptyContainer()
        let context = container.mainContext
        let now = Date(timeIntervalSince1970: 2_000)
        let archived = Area(name: "Preserved archive", type: .neutral)
        archived.archive(now: now.addingTimeInterval(-100))
        context.insert(archived)
        try context.save()
        let archivedID = archived.id
        let archivedAt = archived.archivedAt
        let inbox = try #require(try DefaultAreas.bootstrapIfNoActiveArea(modelContext: context, now: now))
        #expect(inbox.id != archivedID)
        #expect(inbox.systemRole == .taskInbox)
        #expect(archived.id == archivedID)
        #expect(archived.archivedAt == archivedAt)
        #expect(archived.name == "Preserved archive")
        #expect(try context.fetchCount(FetchDescriptor<Area>()) == 2)
        #expect(try DefaultAreas.bootstrapIfNoActiveArea(modelContext: context, now: now) == nil)
    }

    @Test func bootstrapLeavesExistingActiveCustomAreaUntouched() throws {
        let container = try emptyContainer()
        let context = container.mainContext
        let now = Date(timeIntervalSince1970: 3_000)
        let custom = Area(name: "Custom", type: .neutral, createdAt: now, updatedAt: now)
        context.insert(custom)
        try context.save()
        #expect(try DefaultAreas.bootstrapIfNoActiveArea(modelContext: context, now: now.addingTimeInterval(100)) == nil)
        let rows = try context.fetch(FetchDescriptor<Area>())
        #expect(rows.map(\.id) == [custom.id])
        #expect(custom.name == "Custom")
        #expect(custom.updatedAt == now)
        #expect(custom.systemRole == nil)
        #expect(!custom.isArchived)
    }

    @Test(arguments: [false, true])
    func validConnectorTombstoneWithLateHistoryRebindsWithoutLosingIdentity(segmentOnly: Bool) async throws {
        let fixture = try Fixture()
        let context = fixture.container.mainContext
        let root = Todo(title: "Canonical", area: fixture.area)
        let tombstone = Todo(title: "Deleted duplicate", area: fixture.area)
        let link = ExternalTaskLink(provider: .todoist, accountID: "fixture", taskID: "late-history",
            sourceID: "fixture-source", lastSyncedAt: fixture.now)
        root.externalTaskLinkRawValue = try link.encoded()
        var tombstoneLink = link
        tombstoneLink.supersededByTodoID = root.id
        tombstone.externalTaskLinkRawValue = try tombstoneLink.encoded()
        tombstone.softDelete(now: fixture.now)
        context.insert(root)
        context.insert(tombstone)
        let session = fixture.session(area: fixture.area, todo: segmentOnly ? root : tombstone)
        context.insert(session)
        let segment = FlowSegment(session: session, area: fixture.area,
            todo: segmentOnly ? tombstone : root, startedAt: fixture.now, startFocusSeconds: 0)
        context.insert(segment)
        session.resolvedSegments = [segment]
        session.complete(now: fixture.now.addingTimeInterval(60))
        segment.close(at: fixture.now.addingTimeInterval(60), totalFocusSeconds: 60)
        try context.save()
        let sessionID = session.id
        let segmentID = segment.id
        #expect(try await FlowPersistenceMaintenanceActor.run(container: fixture.container, now: fixture.now))
        let reader = ModelContext(fixture.container)
        let repairedSession = try #require(reader.fetch(FetchDescriptor<FlowSession>()).first)
        let repairedSegment = try #require(reader.fetch(FetchDescriptor<FlowSegment>()).first)
        #expect(repairedSession.id == sessionID)
        #expect(repairedSegment.id == segmentID)
        #expect(repairedSession.todo?.id == root.id)
        #expect(repairedSegment.todo?.id == root.id)
        let repairedTombstone = try #require(reader.fetch(FetchDescriptor<Todo>()).first { $0.id == tombstone.id })
        #expect(repairedTombstone.isDeleted)
        #expect(repairedTombstone.externalTaskLink?.supersededByTodoID == root.id)
        // Both healthy-tombstone queries also run after the references are repaired.
        #expect(!(try await FlowPersistenceMaintenanceActor.run(container: fixture.container, now: fixture.now)))
    }

    @Test func detectionCooldownPreservesIdleFloorAndScalesWithMeasuredWork() {
        #expect(FlowPersistenceMaintenanceActor.detectionCooldown(for: .zero) == .milliseconds(25))
        #expect(FlowPersistenceMaintenanceActor.detectionCooldown(for: .milliseconds(1)) == .milliseconds(25))
        #expect(FlowPersistenceMaintenanceActor.detectionCooldown(for: .milliseconds(20)) == .milliseconds(300))
        #expect(FlowPersistenceMaintenanceActor.detectionCooldown(for: .seconds(1)) == .seconds(15))
    }

    @Test func orphanHistoryQueriesCoverMultipleIdentifierBatchesAndPreserveUnrelatedProgress() throws {
        let fixture = try Fixture()
        let context = fixture.container.mainContext
        let unrelated = Todo(title: "Unrelated measured task", area: fixture.area,
            measurement: .minutes, plannedAmount: 100)
        unrelated.actualProgress = 17
        unrelated.recordedFocusSeconds = 1_020
        context.insert(unrelated)
        var orphans: [Todo] = []
        var historyIDs = Set<UUID>()
        var segmentIDs = Set<UUID>()
        for index in 0..<65 {
            let orphan = Todo(title: "Orphan \(index)", area: fixture.area)
            orphan.area = nil
            context.insert(orphan)
            orphans.append(orphan)
            // Alternate session-only and segment-only evidence across ID batches.
            let session = fixture.session(area: fixture.area, todo: index.isMultiple(of: 2) ? orphan : unrelated)
            context.insert(session)
            historyIDs.insert(session.id)
            if !index.isMultiple(of: 2) {
                let segment = FlowSegment(session: session, area: fixture.area, todo: orphan,
                    startedAt: fixture.now, startFocusSeconds: 0)
                context.insert(segment)
                session.resolvedSegments = [segment]
                segment.close(at: fixture.now.addingTimeInterval(60), totalFocusSeconds: 60)
                segmentIDs.insert(segment.id)
            }
            session.complete(now: fixture.now.addingTimeInterval(60))
        }
        try context.save()
        let ids = Set(orphans.map(\.id))
        let result = try OrphanTodoReconciler().reconcile(modelContext: context, now: fixture.now)
        #expect(result.reconnectedFromHistoryCount == 65)
        #expect(!result.reconciledHabitDuplicates)
        #expect(orphans.allSatisfy { $0.area?.id == fixture.area.id })
        #expect(Set(orphans.map(\.id)) == ids)
        #expect(Set(try context.fetch(FetchDescriptor<FlowSession>()).map(\.id)) == historyIDs)
        #expect(Set(try context.fetch(FetchDescriptor<FlowSegment>()).map(\.id)) == segmentIDs)
        #expect(unrelated.actualProgress == 17)
        #expect(unrelated.recordedFocusSeconds == 1_020)
        #expect(!(try OrphanTodoReconciler().reconcile(modelContext: context, now: fixture.now).changed))
    }

    private func emptyContainer() throws -> ModelContainer {
        let schema = AppModelContainerFactory.schema
        return try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        ])
    }

    private func waitForPasses(_ count: Int, gate: MaintenanceGate) async -> Bool {
        for _ in 0..<200 {
            if await gate.passCount() >= count { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    private func eventually(attempts: Int = 100, _ condition: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<attempts {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    @MainActor
    private final class Fixture {
        let container: ModelContainer
        let area = Area(name: "Isolated fixture", type: .neutral)
        let now = Date.now
        let inbox: Area
        let center = NotificationCenter()
        let suite = "FlowPersistenceMaintenanceTests.\(UUID().uuidString)"
        let defaults: UserDefaults

        init() throws {
            let schema = AppModelContainerFactory.schema
            container = try ModelContainer(for: schema, configurations: [
                ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
            ])
            defaults = try #require(UserDefaults(suiteName: suite))
            inbox = DefaultAreas.makeTaskInbox(now: now.addingTimeInterval(-100))
            container.mainContext.insert(inbox)
            container.mainContext.insert(area)
            try container.mainContext.save()
        }

        deinit { defaults.removePersistentDomain(forName: suite) }

        func store(gate: MaintenanceGate) -> ActiveFlowStore {
            ActiveFlowStore(defaults: defaults, notifications: ScreenshotFlowNotificationService(),
                persistenceNotificationCenter: center, maintenanceDelay: .milliseconds(10),
                runMaintenance: { _, _ in await gate.run(); return false })
        }

        func session(area: Area, todo: Todo? = nil) -> FlowSession {
            FlowSession(area: area, todo: todo, mode: .twentyFiveFive,
                startedAt: now, plannedEndAt: now.addingTimeInterval(1_500),
                plannedFocusDurationSeconds: 1_500, plannedBreakDurationSeconds: 300)
        }
    }
}

private actor MaintenanceGate {
    private let blockFirst: Bool
    private var count = 0
    private var waiter: CheckedContinuation<Void, Never>?
    private var released = false

    init(blockFirst: Bool) { self.blockFirst = blockFirst }
    func passCount() -> Int { count }
    func run() async {
        count += 1
        if blockFirst && count == 1 && !released {
            await withCheckedContinuation { waiter = $0 }
        }
    }
    func release() {
        released = true
        waiter?.resume()
        waiter = nil
    }
}

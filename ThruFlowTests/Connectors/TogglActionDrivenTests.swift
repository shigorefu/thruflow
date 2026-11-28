import Foundation
import SwiftData
import Testing
@testable import ThruFlow

@MainActor
struct TogglActionDrivenTests {
    @Test func productionFileLoadsLazilyAfterExplicitAction() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("queue.json")
        let initial = TogglExportState(configuration: TogglConfiguration(account: ConnectorAccount(id: "old", name: "Old")))
        let storage = TogglBackgroundFileStorage(url: url)
        try await storage.save(initial)
        let store = TogglExportStore(credentials: InMemoryConnectorCredentials(), storage: TogglFileStorage(url: url))
        #expect(store.configuration == nil)

        let later = TogglExportState(configuration: TogglConfiguration(account: ConnectorAccount(id: "new", name: "New")))
        try await storage.save(later)
        await store.loadLocalState()
        #expect(store.configuration?.account.id == "new")
        #expect(store.errorMessage == nil)
    }

    @Test func unchangedExplicitSyncDoesNotRewriteOutboxOrContactProvider() async throws {
        let schema = AppModelContainerFactory.schema
        let container = try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        ])
        let storage = CountingTogglActionStorage()
        storage.state.configuration = TogglConfiguration(
            account: ConnectorAccount(id: "1", name: "Test"), workspaceID: 10,
            areaProjects: [UUID().uuidString: 20], enabledAt: .distantPast, isEnabled: true
        )
        let client = CountingTogglActionClient()
        let store = TogglExportStore(credentials: InMemoryConnectorCredentials(), storage: storage,
                                    deviceID: "device-a", factory: { _ in client })
        await store.synchronize(modelContext: container.mainContext)
        await store.synchronizeAfterUserAction(modelContainer: container)
        #expect(storage.saves == 0)
        #expect(client.calls == 0)
        #expect(store.lastSyncResult == .noNewEntries)
    }

    @Test func backgroundCandidatesExcludeCapturedSessions() async throws {
        let schema = AppModelContainerFactory.schema
        let container = try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        ])
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let area = Area(name: "Study", type: .neutral)
        let session = FlowSession(area: area, mode: .twentyFiveFive, phase: .completed, status: .completed,
            startedAt: start, plannedEndAt: start.addingTimeInterval(1500), endedAt: start.addingTimeInterval(600),
            plannedFocusDurationSeconds: 1500, actualFocusDurationSeconds: 600, plannedBreakDurationSeconds: 300,
            createdAt: start)
        session.recordingDeviceID = "device-a"
        let segment = FlowSegment(session: session, area: area, todo: nil, startedAt: start, startFocusSeconds: 0)
        segment.close(at: start.addingTimeInterval(600), totalFocusSeconds: 600)
        session.segments = [segment]
        container.mainContext.insert(area)
        container.mainContext.insert(session)
        container.mainContext.insert(segment)
        try container.mainContext.save()
        let configuration = TogglConfiguration(account: ConnectorAccount(id: "1", name: "Test"),
            workspaceID: 10, areaProjects: [area.id.uuidString: 20], enabledAt: start.addingTimeInterval(-1), isEnabled: true)
        let jobs = try await TogglExportDataActor.candidates(container: container, configuration: configuration,
            deviceID: "device-a", capturedSessionIDs: [], now: start.addingTimeInterval(1000))
        #expect(jobs.count == 1)
        #expect(jobs.first?.payload.duration == 600)
        let excluded = try await TogglExportDataActor.candidates(container: container, configuration: configuration,
            deviceID: "device-a", capturedSessionIDs: [session.id], now: start.addingTimeInterval(1000))
        #expect(excluded.isEmpty)
    }

    @Test func committedActionWithUnsavedEditorDoesNotStartSync() async throws {
        let schema = AppModelContainerFactory.schema
        let container = try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        ])
        let storage = CountingTogglActionStorage()
        let client = CountingTogglActionClient()
        let store = TogglExportStore(credentials: InMemoryConnectorCredentials(), storage: storage,
                                    deviceID: "device-a", factory: { _ in client })
        container.mainContext.insert(Area(name: "Unsaved", type: .neutral))
        await store.synchronizeAfterUserAction(modelContainer: container)
        #expect(store.errorMessage == ConnectorStoreError.busy.localizedDescription)
        #expect(storage.saves == 0)
        #expect(client.calls == 0)
    }
}

@MainActor private final class CountingTogglActionStorage: TogglExportStorage {
    var state = TogglExportState()
    var saves = 0
    func load() throws -> TogglExportState { state }
    func save(_ value: TogglExportState) throws { saves += 1; state = value }
}

@MainActor private final class CountingTogglActionClient: TogglTrackClientProtocol {
    var calls = 0
    func account() async throws -> ConnectorAccount { calls += 1; return ConnectorAccount(id: "1", name: "Test") }
    func workspaces() async throws -> [TogglWorkspace] { calls += 1; return [] }
    func projects() async throws -> [TogglProject] { calls += 1; return [] }
    func create(_ payload: TogglTimePayload) async throws -> Int64 { calls += 1; return 42 }
    func find(_ payload: TogglTimePayload) async throws -> Int64? { calls += 1; return nil }
}

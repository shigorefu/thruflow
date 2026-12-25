#if THRUFLOW_LOCAL_BETA
import Foundation
import SwiftData
import Testing
@testable import ThruFlow

@MainActor
struct BetaWorkspaceDocumentTests {
    private func memory() throws -> ModelContainer {
        let schema = AppModelContainerFactory.schema
        let configuration = ModelConfiguration(
            schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none
        )
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private func encoded(_ context: ModelContext) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(BetaWorkspaceDocument(reading: context))
    }

#if os(macOS)
    @Test func twoClientsShareOnlyTheEphemeralWorkspace() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.currentDirectoryURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("server/workspace")
        process.arguments = ["-B", "-c", """
            import sys
            from pathlib import Path
            from beta_server import create_server
            with create_server(Path(sys.argv[1]), 0) as server:
                print(server.server_port, flush=True)
                server.serve_forever()
            """, root.path]
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        defer {
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
        }
        let line = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
        let port = try #require(UInt16(line.trimmingCharacters(in: .whitespacesAndNewlines)))
        let token = root.appendingPathComponent("client-token")
        let first = try BetaWorkspaceClient(tokenURL: token, port: port)
        let second = try BetaWorkspaceClient(tokenURL: token, port: port)
        let projection = try memory()
        let context = projection.mainContext
        let initial = try await first.load()
        try initial.restore(into: context)
        _ = try await second.load()
        // No-op save must not advance the revision behind the other client.
        try await first.save(BetaWorkspaceDocument(reading: context))
        context.insert(Area(name: "Test only", type: .neutral, sortIndex: 0))
        try context.save()
        let changed = try BetaWorkspaceDocument(reading: context)
        try await second.save(changed)
        await #expect(throws: BetaWorkspaceClient.Failure.conflict) { try await first.save(changed) }
        let restored = try memory()
        try await first.load().restore(into: restored.mainContext)
        #expect(try encoded(context) == encoded(restored.mainContext))
        try await second.save(changed)
        try await first.save(.empty)
    }
#endif

    @Test func allEightModelsRoundTripWithHistoryAndInverses() throws {
        let source = try memory()
        let context = source.mainContext
        let start = Date(timeIntervalSinceReferenceDate: 768_123_456.25)
        let end = start.addingTimeInterval(1_500)
        let area = Area(name: "Study", type: .neutral, sortIndex: 7)
        area.habitPausePeriodsRawValue = "[]"
        let project = Project(name: "Chapter", notes: "Reading", area: area)
        project.habitSettingsRawValue = "{}"
        let task = Todo(
            title: "Review", notes: "Draft", hashtags: ["exam"], area: area, project: project,
            habitOccurrence: true, measurement: .minutes, priority: .high, plannedAmount: 25,
            actualProgress: 25, focusDurationSeconds: 1_500, status: .completed, completedAt: end,
            scheduledDate: start, scheduledTimeMinutes: 710, reminderEnabled: true,
            deadline: end, sortIndex: 8, createdAt: start, updatedAt: end
        )
        task.habitOwnerKeyRawValue = "task:\(task.id)"
        task.scheduledTimeUpdatedAt = start
        let session = FlowSession(
            recordingDeviceID: "test-client", area: area, todo: task, intent: "Practice",
            result: "Reviewed", mode: .twentyFiveFive, startedAt: start, plannedEndAt: end,
            endedAt: end, plannedFocusDurationSeconds: 1_500, actualFocusDurationSeconds: 1_500,
            plannedBreakDurationSeconds: 300, wasPaused: true, interruptionCount: 1, runtimeRevision: 7
        )
        session.statusRawValue = "completed"
        session.phaseRawValue = "historical"
        session.seriesID = nil
        let segment = FlowSegment(session: session, area: area, todo: task, startedAt: start, startFocusSeconds: 0)
        segment.close(at: end, totalFocusSeconds: 1_500)
        let pause = FlowBreak(
            seriesID: session.id, previousSessionID: session.id, startedAt: end,
            timerStoppedAt: end.addingTimeInterval(180), plannedDurationSeconds: 300
        )
        let activity = DayActivity(name: "Walk", symbol: "figure.walk", areaID: area.id)
        let interval = ActivityInterval(activity: activity, at: end.addingTimeInterval(300))
        activity.name = "After lunch"
        context.insert(area)
        context.insert(project)
        context.insert(task)
        context.insert(session)
        context.insert(segment)
        context.insert(pause)
        context.insert(activity)
        context.insert(interval)
        try context.save()

        let data = try encoded(ModelContext(source))
        let decoded = try JSONDecoder().decode(BetaWorkspaceDocument.self, from: data)
        let destination = try memory()
        try decoded.restore(into: destination.mainContext)
        let restored = ModelContext(destination)
        let sessionCopy = try #require(restored.fetch(FetchDescriptor<FlowSession>()).first)
        #expect(sessionCopy.id == session.id)
        #expect(sessionCopy.seriesID == nil)
        #expect(sessionCopy.phaseRawValue == "historical")
        #expect(sessionCopy.todo?.project?.direction?.id == area.id)
        #expect(sessionCopy.todo?.habitOwnerKeyRawValue == task.habitOwnerKeyRawValue)
        #expect(sessionCopy.resolvedSegments.first?.id == segment.id)
        #expect(sessionCopy.resolvedSegments.first?.todo?.id == task.id)
        let restoredInterval = try #require(restored.fetch(FetchDescriptor<ActivityInterval>()).first)
        #expect(restoredInterval.activityID == activity.id)
        #expect(restoredInterval.name == "Walk")
        #expect(restoredInterval.endedAt == nil)
        #expect(try encoded(restored) == data)
        #expect(throws: BetaWorkspaceDocument.Failure.occupied) { try decoded.restore(into: restored) }
        #expect(try encoded(restored) == data)
    }

    @Test func refusesDiskStoresAndUncommittedChanges() throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let schema = AppModelContainerFactory.schema
        let config = ModelConfiguration(schema: schema, url: root.appending(path: "fixture.store"), cloudKitDatabase: .none)
        let disk = try ModelContainer(for: schema, configurations: [config])
        let memory = try memory()
        memory.mainContext.insert(Area(name: "Unsaved", type: .neutral))
        for context in [disk.mainContext, memory.mainContext] {
            #expect(throws: BetaWorkspaceDocument.Failure.unsafeContext) {
                _ = try BetaWorkspaceDocument(reading: context)
            }
            #expect(throws: BetaWorkspaceDocument.Failure.unsafeContext) {
                try BetaWorkspaceDocument.empty.restore(into: context)
            }
        }
        #expect(memory.mainContext.hasChanges)
        #expect(try disk.mainContext.fetchCount(FetchDescriptor<Area>()) == 0)
    }

    @Test func rejectsUnexpectedVersionDuplicateIDsAndDanglingLinksBeforeInsertion() throws {
        let source = try memory()
        let area = Area(name: "Work", type: .neutral)
        source.mainContext.insert(area)
        source.mainContext.insert(Todo(title: "Plan", area: area))
        try source.mainContext.save()
        let data = try encoded(source.mainContext)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let areas = try #require(object["areas"] as? [[String: Any]])
        var badVersion = object
        badVersion["version"] = 1
        var duplicate = object
        duplicate["areas"] = areas + areas
        var missingParent = object
        missingParent["areas"] = [[String: Any]]()
        let destination = try memory()
        let context = destination.mainContext
        for malformed in [badVersion, duplicate, missingParent] {
            let json = try JSONSerialization.data(withJSONObject: malformed)
            let doc = try JSONDecoder().decode(BetaWorkspaceDocument.self, from: json)
            #expect(throws: BetaWorkspaceDocument.Failure.invalidDocument) { try doc.restore(into: context) }
            #expect(!context.hasChanges)
            #expect(try context.fetchCount(FetchDescriptor<Area>()) == 0)
        }
    }
}
#endif

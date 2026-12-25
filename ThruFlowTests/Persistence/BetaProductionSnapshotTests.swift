#if DEBUG && os(macOS)
import Foundation
import SQLite3
import SwiftData
import Testing
@testable import ThruFlow

struct BetaProductionSnapshotTests {
    @Test func committedWALIsVisibleAndEditsStayInOneGeneration() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("import.store")
        let mirrors = root.appendingPathComponent("mirrors")
        try withWritableFixture(source) { writer in
            try execute("PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0", on: writer)
            try execute("CREATE TABLE sample(value INTEGER); INSERT INTO sample VALUES(1)", on: writer)
            let copy = try BetaProductionSnapshot.prepare(source: source, in: mirrors)
            try withWritableFixture(copy) { editor in
                let original = try value(in: editor)
                #expect(original == 1)
                try execute("UPDATE sample SET value=42", on: editor)
                let unmodified = try value(in: writer)
                #expect(unmodified == 1)
                try execute("UPDATE sample SET value=2", on: writer)
                let refreshed = try BetaProductionSnapshot.prepare(source: source, in: mirrors)
                #expect(refreshed != copy)
                try withWritableFixture(refreshed) { reader in
                    let updated = try value(in: reader)
                    #expect(updated == 2)
                }
                let edited = try value(in: editor)
                #expect(edited == 42)
            }
        }
    }

    @Test func missingAndDamagedImportsLeaveExistingGenerationsAlone() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let mirrors = root.appendingPathComponent("mirrors")
        try files.createDirectory(at: mirrors, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let retained = mirrors.appendingPathComponent("retained")
        let marker = Data("existing generation".utf8)
        try marker.write(to: retained)
        let source = root.appendingPathComponent("import.store")

        #expect(throws: (any Error).self) { try BetaProductionSnapshot.prepare(source: source, in: mirrors) }
        #expect(!files.fileExists(atPath: source.path))
        try Data(repeating: 0x78, count: 4096).write(to: source)
        #expect(throws: (any Error).self) { try BetaProductionSnapshot.prepare(source: source, in: mirrors) }
        let contents = try files.contentsOfDirectory(atPath: mirrors.path)
        #expect(contents == ["retained"])
        let retainedMarker = try Data(contentsOf: retained)
        #expect(retainedMarker == marker)
    }

    @MainActor @Test func persistentCopyPreservesEditsAndNormalizesOptionalWorkOnce() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let source = root.appendingPathComponent("ProductionPreview-import.store")
        // The shipped 1.5.x store predates both sandbox-only activity models.
        let schema = Schema([Area.self, Project.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let configuration = ModelConfiguration(schema: schema, url: source, cloudKitDatabase: .none)
        let original = try ModelContainer(for: schema, configurations: [configuration])
        let area = Area(name: "Imported", type: .nice)
        let legacy = Area(name: "Legacy", type: .nice)
        legacy.typeRawValue = "bonus"
        let habit = Area(name: "Habit", type: .habit)
        let todo = Todo(title: "Task", area: area, priority: .low, isRoomIfPossible: true)
        let session = FlowSession(
            area: area, todo: todo, mode: .twentyFiveFive, startedAt: .now, plannedEndAt: .now,
            plannedFocusDurationSeconds: 1500, plannedBreakDurationSeconds: 300
        )
        original.mainContext.insert(session)
        original.mainContext.insert(legacy)
        original.mainContext.insert(habit)
        try original.mainContext.save()
        let bytes = try Data(contentsOf: source)
        let wal = URL(fileURLWithPath: source.path + "-wal")
        let walBytes = try? Data(contentsOf: wal)
        do {
            let preview = try AppModelContainerFactory.makePersistentBetaContainer(in: root)
            let areas = try preview.mainContext.fetch(FetchDescriptor<Area>())
            #expect(areas.first { $0.id == area.id }?.type == .neutral)
            #expect(areas.first { $0.id == legacy.id }?.typeRawValue == "neutral")
            #expect(areas.first { $0.id == habit.id }?.type == .habit)
            let imported = try #require(preview.mainContext.fetch(FetchDescriptor<Todo>()).first)
            #expect(imported.id == todo.id)
            #expect(imported.priority == .low)
            #expect(!imported.isRoomIfPossible)
            #expect(imported.updatedAt == todo.updatedAt)
            let active = try #require(preview.mainContext.fetch(FetchDescriptor<FlowSession>()).first)
            #expect(active.id == session.id)
            #expect(active.todo?.id == imported.id)
            #expect(active.status == session.status)
            imported.title = "Edited"
            try preview.mainContext.save()
        }
        let reopened = try AppModelContainerFactory.makePersistentBetaContainer(in: root)
        let items = try reopened.mainContext.fetch(FetchDescriptor<Todo>())
        #expect(items.map(\.title) == ["Edited"])
#if THRUFLOW_LOCAL_BETA
        #expect(try reopened.mainContext.fetchCount(FetchDescriptor<DayActivity>()) == 0)
#endif
        #expect(try Data(contentsOf: source) == bytes)
        #expect((try? Data(contentsOf: wal)) == walBytes)
        #expect(todo.title == "Task")
        #expect(todo.isRoomIfPossible)
        #expect(area.type == .nice)
    }

    @MainActor @Test func transientFactoryMountsTheImportAndPreservesIndependentBetaData() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let source = root.appendingPathComponent("ProductionPreview-import.store")
        do {
            let fallback = try AppModelContainerFactory.makeTransientBetaContainer(in: root)
            fallback.mainContext.insert(Area(name: "Beta", type: .neutral))
            try fallback.mainContext.save()
        }
        do {
            let schema = AppModelContainerFactory.schema
            let configuration = ModelConfiguration(schema: schema, url: source, cloudKitDatabase: .none)
            let baseline = try ModelContainer(for: schema, configurations: [configuration])
            baseline.mainContext.insert(Area(name: "Imported", type: .neutral))
            try baseline.mainContext.save()
        }
        do {
            let preview = try AppModelContainerFactory.makeTransientBetaContainer(in: root)
            let imported = try preview.mainContext.fetch(FetchDescriptor<Area>())
            #expect(imported.map(\.name) == ["Imported"])
            preview.mainContext.insert(Area(name: "Transient", type: .neutral))
            try preview.mainContext.save()
        }
        do {
            let fresh = try AppModelContainerFactory.makeTransientBetaContainer(in: root)
            let imported = try fresh.mainContext.fetch(FetchDescriptor<Area>())
            #expect(imported.map(\.name) == ["Imported"])
            let generations = root.appendingPathComponent("ProductionPreview-copies")
            let contents = try files.contentsOfDirectory(atPath: generations.path)
            #expect(contents.count == 1)
        }
        try files.removeItem(at: source)
        let fallback = try AppModelContainerFactory.makeTransientBetaContainer(in: root)
        let local = try fallback.mainContext.fetch(FetchDescriptor<Area>())
        #expect(local.map(\.name) == ["Beta"])
    }

    private struct FixtureError: Error {}

    private func withWritableFixture(_ url: URL, _ body: (OpaquePointer) throws -> Void) throws {
        var database: OpaquePointer?
        let result = sqlite3_open(url.path, &database)
        defer { sqlite3_close(database) }
        guard result == SQLITE_OK, let database else { throw FixtureError() }
        try body(database)
    }

    private func execute(_ sql: String, on database: OpaquePointer) throws {
        guard sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else { throw FixtureError() }
    }

    private func value(in database: OpaquePointer) throws -> Int32 {
        var statement: OpaquePointer?
        let result = sqlite3_prepare_v2(database, "SELECT value FROM sample", -1, &statement, nil)
        defer { sqlite3_finalize(statement) }
        guard result == SQLITE_OK, sqlite3_step(statement) == SQLITE_ROW else { throw FixtureError() }
        return sqlite3_column_int(statement, 0)
    }
}
#endif

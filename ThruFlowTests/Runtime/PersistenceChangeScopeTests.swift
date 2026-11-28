import Foundation
import SwiftData
import Testing
@testable import ThruFlow

@MainActor
struct PersistenceChangeScopeTests {
    @Test func delayedBackgroundSaveNeedsNoLiveSenderOrContainer() async throws {
        let notification = try await backgroundSaveNotification()
        // The posting actor, context owner and temporary container have left
        // scope. This models Combine.receive(on:) delivering on the UI executor.
        await Task.yield()
        #expect(PersistenceChangeScope.affects(notification, entities: ["Todo"]))
        #expect(!PersistenceChangeScope.affects(notification, entities: ["FlowSession"]))
    }

    @Test func unidentifiedNotificationConservativelyRefreshes() {
        // The sender is intentionally irrelevant, including after an async hop.
        let notification = Notification(name: ModelContext.didSave, object: NSObject())
        #expect(PersistenceChangeScope.affects(notification, entities: ["Todo"]))
    }

    private func backgroundSaveNotification() async throws -> Notification {
        let schema = AppModelContainerFactory.schema
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        return try await Task.detached {
            let writer = ScopeSaveActor(modelContainer: container)
            return try await writer.saveNotification()
        }.value
    }
}

@ModelActor
private actor ScopeSaveActor {
    func saveNotification() throws -> Notification {
        let capture = ScopeNotificationCapture()
        let center = NotificationCenter.default
        let token = center.addObserver(forName: ModelContext.didSave, object: modelContext, queue: nil) {
            capture.store($0)
        }
        defer { center.removeObserver(token) }
        modelContext.insert(Todo(title: "Isolated background fixture"))
        try modelContext.save()
        return try #require(capture.value())
    }
}

private nonisolated final class ScopeNotificationCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var notification: Notification?

    func store(_ value: Notification) {
        lock.lock()
        defer { lock.unlock() }
        notification = value
    }

    func value() -> Notification? {
        lock.lock()
        defer { lock.unlock() }
        return notification
    }
}

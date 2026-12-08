import Foundation
import SwiftData

/// An exact, synchronous classification of our clean-context mode commit.
/// Capture the Boolean before hopping executors; never keep a live sender.
nonisolated final class FlowModeOnlySaveScope: @unchecked Sendable {
    static let shared = FlowModeOnlySaveScope()
    private let lock = NSLock()
    private var expected: (context: ObjectIdentifier, session: PersistentIdentifier)?

    @MainActor
    func saving<T>(context: ModelContext, session: PersistentIdentifier, _ save: () throws -> T) rethrows -> T {
        lock.lock()
        expected = (ObjectIdentifier(context), session)
        lock.unlock()
        defer {
            lock.lock()
            expected = nil
            lock.unlock()
        }
        return try save()
    }

    func contains(_ notification: Notification) -> Bool {
        guard notification.name == ModelContext.didSave,
              let sender = notification.object as? ModelContext else { return false }
        lock.lock()
        let scope = expected
        lock.unlock()
        guard let scope, ObjectIdentifier(sender) == scope.context else { return false }
        func identifiers(_ key: ModelContext.NotificationKey) -> Set<PersistentIdentifier>? {
            let value = notification.userInfo?[key.rawValue] ?? notification.userInfo?[key]
            if let values = value as? [PersistentIdentifier] { return Set(values) }
            if let values = value as? Set<PersistentIdentifier> { return values }
            return nil
        }
        // SwiftData omits empty identifier lists. A known update is required;
        // inserts/deletes, other updated records and unknown notifications reload.
        guard identifiers(.updatedIdentifiers) == [scope.session] else { return false }
        for key: ModelContext.NotificationKey in [.insertedIdentifiers, .deletedIdentifiers] {
            if let values = identifiers(key), !values.isEmpty { return false }
            if let value = notification.userInfo?[key.rawValue] ?? notification.userInfo?[key],
               !(value is [PersistentIdentifier]), !(value is Set<PersistentIdentifier>) { return false }
        }
        return true
    }
}

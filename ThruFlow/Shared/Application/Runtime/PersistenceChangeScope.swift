import CoreData
import Foundation
import SwiftData

/// SwiftData save notifications carry stable entity identifiers. Filter local
/// saves before scheduling a fresh read; an OS event without detail stays safe.
nonisolated enum PersistenceChangeScope {
    static func affects(_ notification: Notification, entities: Set<String>, container: ModelContainer? = nil) -> Bool {
        if notification.name == ModelContext.didSave {
            if let container, let sender = notification.object as? ModelContext,
               sender.container !== container { return false }
            let keys: [ModelContext.NotificationKey] = [.insertedIdentifiers, .updatedIdentifiers, .deletedIdentifiers]
            var identifiers: [PersistentIdentifier] = []
            var hasDetails = false
            for key in keys {
                let value = notification.userInfo?[key.rawValue] ?? notification.userInfo?[key]
                if let values = value as? [PersistentIdentifier] {
                    hasDetails = true
                    identifiers += values
                } else if let values = value as? Set<PersistentIdentifier> {
                    hasDetails = true
                    identifiers += values
                }
            }
            if !hasDetails { return true }
            return identifiers.contains { entities.contains($0.entityName) }
        }
        if notification.name == .NSManagedObjectContextDidSave {
            let keys = [NSInsertedObjectsKey, NSUpdatedObjectsKey, NSDeletedObjectsKey]
            let objects = keys.flatMap { notification.userInfo?[$0] as? Set<NSManagedObject> ?? [] }
            return objects.isEmpty || objects.contains { $0.entity.name.map(entities.contains) ?? true }
        }
        return true
    }
}

import Foundation
import SwiftData

/// Read only immutable save identifiers. A notification can outlive its posting
/// context/container or arrive on another executor; never inspect its sender or
/// managed objects. Events without identifier detail conservatively invalidate.
nonisolated enum PersistenceChangeScope {
    static func affects(_ notification: Notification, entities: Set<String>) -> Bool {
        if notification.name == ModelContext.didSave {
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
        return true
    }
}

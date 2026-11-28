#if os(macOS) || os(iOS)
import Foundation
import SwiftData

nonisolated struct ConnectorLinkedTask: Sendable {
    let id: UUID
    let link: ExternalTaskLink
    let isCheckbox: Bool
}

@ModelActor
actor ConnectorPersistenceActor {
    /// Construct the context away from MainActor. Models never leave this actor.
    nonisolated static func perform<Result: Sendable>(
        modelContainer: ModelContainer,
        operation: @escaping @Sendable (ConnectorPersistenceActor) async throws -> Result
    ) async throws -> Result {
        try await Task.detached(priority: .utility) {
            try Task.checkCancellation()
            return try await operation(ConnectorPersistenceActor(modelContainer: modelContainer))
        }.value
    }

    func linkedTasks(provider: ConnectorProviderID, accountID: String) throws -> [ConnectorLinkedTask] {
        try modelContext.fetch(FetchDescriptor<Todo>(predicate: #Predicate {
            $0.externalTaskLinkRawValue != nil && $0.deletedAt == nil && $0.archivedAt == nil
        })).compactMap { todo in
            guard !todo.isArchived, let link = todo.externalTaskLink,
                  link.provider == provider, link.accountID == accountID,
                  link.supersededByTodoID == nil else { return nil }
            return ConnectorLinkedTask(id: todo.id, link: link, isCheckbox: todo.measurement == .checkbox)
        }
    }

    func hasPendingCompletion(todoID: UUID, identity: ExternalTaskLink.Identity, changeID: UUID) throws -> Bool {
        guard let todo = try modelContext.fetch(FetchDescriptor<Todo>(predicate: #Predicate { $0.id == todoID })).first,
              !todo.isDeleted, !todo.isArchived, todo.measurement == .checkbox,
              let link = todo.externalTaskLink, link.identity == identity,
              link.supersededByTodoID == nil,
              link.completionChanges?.contains(where: { $0.id == changeID }) == true,
              link.acknowledgedCompletionIDs?.contains(changeID) != true else { return false }
        return true
    }

    func prepareImport(_ tasks: [ConnectorTask], provider: ConnectorProviderID,
                       accountID: String) throws -> ConnectorImportPreparation {
        let incomingIDs = Set(tasks.map(\.id))
        let linked = try modelContext.fetch(FetchDescriptor<Todo>(predicate: #Predicate {
            $0.externalTaskLinkRawValue != nil
        }))
        let ids = try linked.compactMap { todo -> UUID? in
            guard let raw = todo.externalTaskLinkRawValue else { return nil }
            // Validate before planning. Corrupt metadata must never create a new
            // identity under an apparently absent imported Task.
            let link = try ExternalTaskLink.decode(raw)
            return link.provider == provider && link.accountID == accountID && incomingIDs.contains(link.taskID)
                ? todo.id : nil
        }
        var first = FetchDescriptor<Todo>(sortBy: [SortDescriptor(\Todo.sortIndex)])
        first.fetchLimit = 1
        let insertionIndex = (try modelContext.fetch(first).first?.sortIndex ?? 0) - 1
        return ConnectorImportPreparation(existingTodoIDs: ids, insertionSortIndex: insertionIndex)
    }
}

nonisolated struct ConnectorImportPreparation: Sendable {
    let existingTodoIDs: [UUID]
    let insertionSortIndex: Int
}
#endif

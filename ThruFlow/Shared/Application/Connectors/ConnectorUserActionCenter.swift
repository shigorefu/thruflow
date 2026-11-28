import Foundation
import SwiftData

/// Explicit application commands publish only after their transaction commits.
/// Persistence notifications and lifecycle changes never publish these intents.
@MainActor
enum ConnectorUserActionCenter {
    enum Action: Sendable {
        case taskCompletion([UUID])
        case flowHistory([UUID])
    }
    struct Request {
        let action: Action
        let modelContainer: ModelContainer
    }
    static let notification = Notification.Name("ThruFlow.connectorUserActionCommitted")

    static func taskCompletionCommitted(todoIDs: [UUID], modelContext: ModelContext) {
        guard !todoIDs.isEmpty else { return }
        post(.taskCompletion(todoIDs), modelContext: modelContext)
    }

    static func flowHistoryCommitted(sessionIDs: [UUID], modelContext: ModelContext) {
        guard !sessionIDs.isEmpty else { return }
        post(.flowHistory(sessionIDs), modelContext: modelContext)
    }

    private static func post(_ action: Action, modelContext: ModelContext) {
        NotificationCenter.default.post(name: notification,
            object: Request(action: action, modelContainer: modelContext.container))
    }
}

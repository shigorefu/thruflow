import Foundation
import SwiftData

struct ProductWidgetSnapshotRequest: Hashable {
    let calendar: Calendar
    let dayBoundary: AppDayBoundary
    let logicalDay: Date
    let revision: Int
}

@MainActor
struct ProductWidgetSnapshotRevisions {
    private(set) var tasks = 0
    private(set) var dots = 0

    mutating func refreshAll() {
        tasks &+= 1
        dots &+= 1
    }

    mutating func recordChange(_ notification: Notification) {
        if PersistenceChangeScope.affects(notification, entities: ["Todo", "Direction", "Project"]) { tasks &+= 1 }
        if PersistenceChangeScope.affects(notification, entities: ["FlowSession", "FlowSegment", "Direction"]) { dots &+= 1 }
    }
}

/// Each widget coalesces independently and rejects obsolete results even when
/// cancellation cannot interrupt an underlying database read immediately.
@MainActor
final class ProductWidgetSnapshotRequestRunner {
    private var generation = 0

    func run<Value: Sendable>(
        delay: Duration = .milliseconds(350),
        load: () async throws -> Value,
        publish: (Value) -> Void
    ) async {
        generation &+= 1
        let request = generation
        do {
            try await Task.sleep(for: delay)
            guard !Task.isCancelled, request == generation else { return }
            let value = try await load()
            guard !Task.isCancelled, request == generation else { return }
            publish(value)
        } catch is CancellationError { }
        catch { PersistenceIssueCenter.shared.log(error, operation: .dataLoad) }
    }
}

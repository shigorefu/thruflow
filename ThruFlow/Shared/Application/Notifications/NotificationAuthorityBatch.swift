import Foundation

nonisolated struct NotificationChannels: Sendable {
    let flows: [UUID: String]
    let tasks: [UUID: String]
}

nonisolated struct TaskAlertChange: Codable, Equatable, Sendable {
    let updatedAt: Date
    let active: Bool
}

nonisolated struct TaskAlertBinding: Codable, Equatable, Sendable {
    let channel: String
    let updatedAt: TimeInterval
    let identifier: String?
}

/// Send active routes with every replacement. Remaining slots drain durable
/// cancellations without treating a capacity eviction as a completed task.
nonisolated struct NotificationAuthorityBatch {
    private let endings: [FlowAlertBinding]
    private let changes: [UUID: TaskAlertChange]
    private let identifiers: [UUID: String]
    let hasMore: Bool
    var sessions: [UUID] { endings.map(\.sessionID) }
    var taskIDs: [UUID] { Array(changes.keys) }
    var isEmpty: Bool { endings.isEmpty && changes.isEmpty }

    init(snapshot: RemoteNotificationSnapshot, outgoing: [RemoteNotificationEvent]) {
        let pending = snapshot.endedFlows ?? []
        endings = Array(pending.prefix(64))
        var routes: [UUID: String] = [:]
        for event in outgoing where event.identifier.hasPrefix("task.reminder.") {
            if let id = UUID(uuidString: String(event.identifier.dropFirst("task.reminder.".count))) {
                routes[id] = event.systemIdentifier
            }
        }
        identifiers = routes
        let all = snapshot.taskChanges ?? [:]
        var selected = all.filter { $0.value.active && routes[$0.key] != nil }
        let cancelled = all.filter { !$0.value.active }.sorted { $0.key.uuidString < $1.key.uuidString }
        let capacity = max(0, 64 - selected.count)
        for (id, change) in cancelled.prefix(capacity) { selected[id] = change }
        changes = selected
        hasMore = pending.count > 64 || (capacity > 0 && cancelled.count > capacity)
    }

    func attach(to sent: inout RemoteNotificationSnapshot, channels: NotificationChannels) {
        sent.endedFlows = endings.compactMap { binding in
            guard let channel = channels.flows[binding.sessionID] else { return nil }
            return FlowAlertBinding(sessionID: binding.sessionID, runtime: binding.runtime, channel: channel)
        }
        sent.tasks = changes.compactMap { id, change in
            guard let channel = channels.tasks[id] else { return nil }
            return TaskAlertBinding(channel: channel, updatedAt: change.updatedAt.timeIntervalSince1970,
                                    identifier: change.active ? identifiers[id] : nil)
        }.sorted { $0.channel < $1.channel }
    }

    func cancelled(_ id: UUID, at date: Date) -> Bool {
        changes[id] == TaskAlertChange(updatedAt: date, active: false)
    }

    func acknowledge(in snapshot: inout RemoteNotificationSnapshot) {
        snapshot.endedFlows?.removeAll { endings.contains($0) }
        for (id, change) in changes where !change.active && snapshot.taskChanges?[id] == change {
            snapshot.taskChanges?[id] = nil
        }
    }
}

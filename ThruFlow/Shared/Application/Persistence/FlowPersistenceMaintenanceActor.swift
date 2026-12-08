import Foundation
import os
import SwiftData

/// Normal imports inspect bounded pages, never materializing completed history.
/// Confirmed corruption retains the existing atomic, history-preserving repair.
@ModelActor
actor FlowPersistenceMaintenanceActor {
    private static let pageSize = 32

    nonisolated static func run(container: ModelContainer, now: Date) async throws -> Bool {
        let task = Task.detached(priority: .background) {
            let worker = FlowPersistenceMaintenanceActor(modelContainer: container)
            return try await worker.repair(now: now)
        }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    func repair(now: Date) async throws -> Bool {
        let signposter = FlowPerformanceSignposts.signposter
        let interval = signposter.beginInterval("FlowPersistenceMaintenance")
        defer { signposter.endInterval("FlowPersistenceMaintenance", interval) }
        modelContext.autosaveEnabled = false
        var changed = false
        if try await needsDefaultAreaRepair() {
            try await Task.sleep(for: .seconds(1))
            try DefaultAreaReconciler().reconcile(modelContext: mutationContext(), now: now)
            // Creation and role adoption save internally too.
            changed = true
        }
        try await pace()
        let candidates = try await taskCandidates()
        if candidates.orphanOrHabit {
            try await Task.sleep(for: .seconds(1))
            let result = try OrphanTodoReconciler().reconcile(modelContext: mutationContext(), now: now)
            changed = changed || result.changed
        }
        if let error = candidates.connectorError { throw error }
        try await pace()
        let lateHistory = candidates.connector ? false : try await hasLateConnectorHistory(candidates.tombstones)
        if candidates.connector || lateHistory {
            try await Task.sleep(for: .seconds(1))
            let repaired = try ConnectorTaskImporter().reconcileDuplicates(modelContext: mutationContext(), now: now)
            changed = changed || repaired
        }
        return changed
    }

    /// Detection may yield; never use its registered objects for a later mutation.
    private func mutationContext() -> ModelContext {
        let context = ModelContext(modelContainer)
        context.autosaveEnabled = false
        return context
    }

    private func needsDefaultAreaRepair() async throws -> Bool {
        var found = false
        var offset = 0
        while true {
            let workStarted = ContinuousClock.now
            let page: [Area] = try fetchPage(offset: offset, sort: [SortDescriptor(\Area.createdAt), SortDescriptor(\Area.id)])
            var needsRepair = false
            for area in page where !area.isArchived && DefaultAreas.isTaskInboxRecord(area) {
                if found || area.systemRole != .taskInbox { needsRepair = true; break }
                found = true
            }
            try await pace(since: workStarted)
            if needsRepair { return true }
            if page.count < Self.pageSize { return !found }
            offset += page.count
        }
    }

    private struct Candidates {
        var orphanOrHabit = false
        var connector = false
        var connectorError: (any Error)?
        var tombstones = Set<UUID>()
    }

    private func taskCandidates() async throws -> Candidates {
        var result = Candidates()
        var habitKeys = Set<String>()
        var connectorRoots: [ExternalTaskLink.Identity: UUID] = [:]
        var tombstones: [(ExternalTaskLink.Identity, UUID, Bool)] = []
        var offset = 0
        let calendar = Calendar.current
        while true {
            let workStarted = ContinuousClock.now
            let page: [Todo] = try fetchPage(offset: offset, sort: [SortDescriptor(\Todo.createdAt), SortDescriptor(\Todo.id)])
            for todo in page {
                if !todo.isDeleted && todo.area == nil { result.orphanOrHabit = true }
                if let raw = todo.externalTaskLinkRawValue {
                    let link: ExternalTaskLink
                    do { link = try ExternalTaskLink.decode(raw) }
                    catch { result.connectorError = error; continue }
                    if let target = link.supersededByTodoID {
                        result.tombstones.insert(todo.id)
                        tombstones.append((link.identity, target, todo.isDeleted))
                    } else if connectorRoots.updateValue(todo.id, forKey: link.identity) != nil {
                        result.connector = true
                    }
                } else if !todo.isArchived && !todo.isDeleted,
                          let definition = HabitDefinition(todo: todo), let date = todo.scheduledDate {
                    let day = calendar.startOfDay(for: date).timeIntervalSinceReferenceDate
                    if !habitKeys.insert("\(definition.ownerKey)|\(day)").inserted { result.orphanOrHabit = true }
                }
            }
            try await pace(since: workStarted)
            if page.count < Self.pageSize {
                for start in stride(from: 0, to: tombstones.count, by: Self.pageSize) {
                    let workStarted = ContinuousClock.now
                    for (identity, target, deleted) in tombstones[start..<min(start + Self.pageSize, tombstones.count)] {
                        if let root = connectorRoots[identity], root != target || !deleted { result.connector = true }
                    }
                    try await pace(since: workStarted)
                }
                return result
            }
            offset += page.count
        }
    }

    private func hasLateConnectorHistory(_ ids: Set<UUID>) async throws -> Bool {
        guard !ids.isEmpty else { return false }
        let identifiers = Array(ids)
        for offset in stride(from: 0, to: identifiers.count, by: Self.pageSize) {
            let workStarted = ContinuousClock.now
            let batch = Array(identifiers[offset..<min(offset + Self.pageSize, identifiers.count)])
            var sessions = FetchDescriptor<FlowSession>(predicate: #Predicate {
                $0.todo.flatMap { batch.contains($0.id) } ?? false
            })
            sessions.fetchLimit = 1
            if try !modelContext.fetch(sessions).isEmpty {
                try await pace(since: workStarted)
                return true
            }
            var segments = FetchDescriptor<FlowSegment>(predicate: #Predicate {
                $0.todo.flatMap { batch.contains($0.id) } ?? false
            })
            segments.fetchLimit = 1
            let found = try !modelContext.fetch(segments).isEmpty
            try await pace(since: workStarted)
            if found { return true }
        }
        return false
    }

    private func fetchPage<Model: PersistentModel>(offset: Int, sort: [SortDescriptor<Model>]) throws -> [Model] {
        try Task.checkCancellation()
        var descriptor = FetchDescriptor<Model>(sortBy: sort)
        descriptor.fetchLimit = Self.pageSize
        descriptor.fetchOffset = offset
        descriptor.includePendingChanges = false
        return try modelContext.fetch(descriptor)
    }

    /// Wall-time duty shaping, not a scheduler or OS CPU guarantee. Measure the
    /// synchronous page (fetch + decoding + validation) before choosing its rest.
    nonisolated static func detectionCooldown(for workDuration: Duration) -> Duration {
        max(.milliseconds(25), workDuration * 15)
    }

    private func pace(since start: ContinuousClock.Instant? = nil) async throws {
        let work = start.map { $0.duration(to: .now) } ?? .zero
        try await Task.sleep(for: Self.detectionCooldown(for: work))
    }
}

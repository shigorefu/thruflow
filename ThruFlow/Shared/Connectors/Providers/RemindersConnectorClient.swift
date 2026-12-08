#if os(macOS) || os(iOS)
import EventKit
import Foundation
import os

/// EventKit reads selected lists and applies explicit completion changes.
@MainActor
final class RemindersConnectorClient: ConnectorClient {
    private var eventStore: EKEventStore?
    private let worker: RemindersConnectorWorker

    init(eventStore: EKEventStore? = nil, installationID: String? = nil) {
        self.eventStore = eventStore
        worker = RemindersConnectorWorker(installationID: installationID ?? Self.localInstallationID())
    }

    func requestAccess() async throws {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess:
            return
        case .notDetermined:
            let granted: Bool
            do {
                let permissionStore = eventStore ?? EKEventStore()
                eventStore = permissionStore
                granted = try await permissionStore.requestFullAccessToReminders()
            } catch {
                throw ConnectorProviderError.accessDenied
            }
            guard granted else { throw ConnectorProviderError.accessDenied }
        default:
            throw ConnectorProviderError.accessDenied
        }
    }

    func account() async throws -> ConnectorAccount {
        try await requestAccess()
        return ConnectorAccount(id: "eventkit", name: String(localized: "Appleリマインダー"))
    }

    func sources() async throws -> [ConnectorSource] {
        try await worker.sources()
    }

    func tasks(sourceIDs: Set<String>) async throws -> [ConnectorTask] {
        try await worker.tasks(sourceIDs: sourceIDs)
    }

    func setCompletion(taskID: String, sourceIDs: Set<String>, change: ConnectorCompletionChange) async throws {
        try await worker.setCompletion(taskID: taskID, sourceIDs: sourceIDs, change: change)
    }

    private static func localInstallationID() -> String {
        let key = "connectors.reminders.installationID"
        if let value = UserDefaults.standard.string(forKey: key), !value.isEmpty {
            return value
        }
        let value = UUID().uuidString
        UserDefaults.standard.set(value, forKey: key)
        return value
    }
}

/// EventKit objects remain within this serial queue, including asynchronous
/// fetch results. Only provider values return to application/UI actors.
private nonisolated struct RemindersConnectorWorker: Sendable {
    private let queue = DispatchQueue(label: "com.shigorefu.thruflow.reminders", qos: .utility)
    let installationID: String

    func sources() async throws -> [ConnectorSource] {
        try Task.checkCancellation()
        let result: [ConnectorSource] = try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do { continuation.resume(returning: try readSources()) }
                catch { continuation.resume(throwing: error) }
            }
        }
        try Task.checkCancellation()
        return result
    }

    private func readSources() throws -> [ConnectorSource] {
        try checkAccess()
        let eventStore = EKEventStore()
        return eventStore.calendars(for: .reminder).map { calendar in
            ConnectorSource(
                id: calendar.calendarIdentifier,
                name: "\(calendar.title) · \(calendar.source.title)"
            )
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func tasks(sourceIDs: Set<String>) async throws -> [ConnectorTask] {
        try Task.checkCancellation()
        let result: [ConnectorTask] = try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do { try beginTaskFetch(sourceIDs: sourceIDs, continuation: continuation) }
                catch { continuation.resume(throwing: error) }
            }
        }
        try Task.checkCancellation()
        return result
    }

    private func beginTaskFetch(
        sourceIDs: Set<String>,
        continuation: CheckedContinuation<[ConnectorTask], any Error>
    ) throws {
        try checkAccess()
        guard !sourceIDs.isEmpty else {
            continuation.resume(returning: [])
            return
        }
        let eventStore = EKEventStore()
        let calendars = eventStore.calendars(for: .reminder).filter {
            sourceIDs.contains($0.calendarIdentifier)
        }
        guard Set(calendars.map(\.calendarIdentifier)) == sourceIDs else {
            throw ConnectorProviderError.sourceUnavailable
        }
        let predicate = eventStore.predicateForReminders(in: calendars)
        eventStore.fetchReminders(matching: predicate) { reminders in
            // EventKit does not specify the callback queue. Transfer ownership
            // back to this operation's queue before reading any returned object.
            queue.async(execute: DispatchWorkItem {
                do {
                    try checkAccess()
                    guard let reminders else { throw ConnectorProviderError.invalidResponse }
                    continuation.resume(returning: try mapTasks(reminders, eventStore: eventStore))
                } catch {
                    continuation.resume(throwing: error)
                }
            })
        }
    }

    private func mapTasks(_ reminders: [EKReminder], eventStore: EKEventStore) throws -> [ConnectorTask] {
        var seen = Set<String>()
        return try reminders.map { reminder in
            let id = RemindersTaskIdentity.make(
                externalID: reminder.calendarItemExternalIdentifier,
                localID: reminder.calendarItemIdentifier,
                installationID: installationID,
                isExchange: reminder.calendar.source.sourceType == .exchange,
                isLocal: reminder.calendar.source.sourceType == .local
            )
            guard seen.insert(id).inserted else {
                throw ConnectorProviderError.ambiguousTaskIdentity
            }
            if id.hasPrefix("external:"), let externalID = reminder.calendarItemExternalIdentifier {
                // A copied reminder can share its server identifier in another list.
                // Check all accessible lists so changing the selection cannot merge copies.
                let matches = eventStore.calendarItems(withExternalIdentifier: externalID)
                    .compactMap { $0 as? EKReminder }
                guard Set(matches.map(\.calendarItemIdentifier)).count <= 1 else {
                    throw ConnectorProviderError.ambiguousTaskIdentity
                }
            }
            var dueComponents = reminder.dueDateComponents
            if dueComponents?.timeZone == nil { dueComponents?.timeZone = .current }
            let dueCalendar = dueComponents?.calendar ?? Calendar(identifier: .gregorian)
            return ConnectorTask(
                id: id,
                sourceID: reminder.calendar.calendarIdentifier,
                title: reminder.title ?? "",
                notes: reminder.notes,
                dueDate: dueComponents.flatMap { dueCalendar.date(from: $0) },
                isCompleted: reminder.isCompleted,
                completedAt: reminder.completionDate,
                // EventKit's URL is user-authored content, not a link to this reminder.
                // There is no documented public deep link to one reminder.
                url: nil
            )
        }
    }

    func setCompletion(taskID: String, sourceIDs: Set<String>, change: ConnectorCompletionChange) async throws {
        try Task.checkCancellation()
        let cancellation = OSAllocatedUnfairLock(initialState: false)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                queue.async {
                    do {
                        try applyCompletion(
                            taskID: taskID, sourceIDs: sourceIDs, change: change,
                            cancellation: cancellation
                        )
                        continuation.resume()
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            cancellation.withLock { $0 = true }
        }
    }

    private func applyCompletion(
        taskID: String, sourceIDs: Set<String>, change: ConnectorCompletionChange,
        cancellation: OSAllocatedUnfairLock<Bool>
    ) throws {
        try checkAccess()
        let eventStore = EKEventStore()
        let matches: [EKReminder]
        if taskID.hasPrefix("external:") {
            matches = eventStore.calendarItems(withExternalIdentifier: String(taskID.dropFirst("external:".count)))
                .compactMap { $0 as? EKReminder }
        } else {
            let prefix = "local:\(installationID):"
            guard taskID.hasPrefix(prefix),
                  let reminder = eventStore.calendarItem(withIdentifier: String(taskID.dropFirst(prefix.count))) as? EKReminder else {
                throw ConnectorProviderError.sourceUnavailable
            }
            matches = [reminder]
        }
        guard matches.count <= 1 else { throw ConnectorProviderError.ambiguousTaskIdentity }
        guard let reminder = matches.first,
              sourceIDs.contains(reminder.calendar.calendarIdentifier),
              reminder.calendar.allowsContentModifications else { throw ConnectorProviderError.sourceUnavailable }
        // Replaying a target state must not complete a second recurrence.
        guard reminder.isCompleted != change.isCompleted else { return }
        guard !cancellation.withLock({ $0 }) else { throw CancellationError() }
        reminder.isCompleted = change.isCompleted
        reminder.completionDate = change.isCompleted ? change.createdAt : nil
        do { try eventStore.save(reminder, commit: true) }
        catch {
            eventStore.reset()
            throw ConnectorProviderError.serviceUnavailable
        }
    }

    private func checkAccess() throws {
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else {
            throw ConnectorProviderError.accessDenied
        }
    }

}

nonisolated enum RemindersTaskIdentity {
    static func make(externalID: String?, localID: String, installationID: String, isExchange: Bool, isLocal: Bool = false) -> String {
        if !isExchange, !isLocal, let externalID, !externalID.isEmpty {
            return "external:\(externalID)"
        }
        // Apple documents Exchange and on-device reminder external IDs as device-specific.
        // Fallback IDs can only deduplicate on this installation.
        return "local:\(installationID):\(localID)"
    }
}
#endif

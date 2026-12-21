import Foundation
import Testing
@testable import ThruFlow

@MainActor
struct TaskReminderDeliveryTests {
    @Test func serverOnlyReminderIsReconciledWithoutLocalBackup() async {
        let clock = Date(timeIntervalSince1970: 2_000_000_000)
        let item = request(date: clock.addingTimeInterval(60))
        let event = RemoteNotificationEvent(identifier: item.identifier, version: UUID().uuidString,
            fireAt: item.fireDate.timeIntervalSince1970, title: item.title, body: item.body, badge: 0)
        let center = FakeTaskCenter()
        let pending = PendingTaskNotification.reconcile(local: [], scheduled: [event], remoteEnabled: true)
        #expect(pending.first?.reminder == item)
        center.requests[item.identifier] = pending.first
        let delivery = TaskReminderDelivery(center: center, now: { clock })
        delivery.update(requests: [item], retainedTaskIDs: [item.taskID])
        await delivery.waitUntilIdle()
        #expect(center.additions.isEmpty)
        delivery.update(requests: [], retainedTaskIDs: [])
        await delivery.waitUntilIdle()
        #expect(center.requests.isEmpty)

        let local = PendingTaskNotification.reconcile(local: [], scheduled: [event], remoteEnabled: false)
        center.requests[item.identifier] = local.first
        delivery.update(requests: [item], retainedTaskIDs: [item.taskID])
        await delivery.waitUntilIdle()
        #expect(center.additions == [item])
    }

    @Test func completedAndDisabledRemindersPublishTheirChangeWithoutHistoricalReplay() {
        let calendar = Calendar(identifier: .gregorian)
        let day = calendar.startOfDay(for: Date(timeIntervalSince1970: 2_000_000_000))
        let area = Area(name: "Area", type: .neutral)
        let active = Todo(title: "Active", area: area, scheduledDate: day,
                          scheduledTimeMinutes: 600, reminderEnabled: true, updatedAt: day)
        let completed = Todo(title: "Done", area: area, status: .completed, scheduledDate: day,
                             scheduledTimeMinutes: 600, reminderEnabled: true, updatedAt: day)
        let disabled = Todo(title: "Disabled", area: area, updatedAt: day)
        let past = Todo(title: "Past", area: area, status: .completed, scheduledDate: day,
                        scheduledTimeMinutes: 10, reminderEnabled: true, updatedAt: day)
        let state = TaskReminderPlan().serverStates(todos: [past, active, completed, disabled],
            previous: [disabled.id], calendar: calendar, now: day.addingTimeInterval(3600))
        #expect(state.updatedAt == [active.id: day, completed.id: day, disabled.id: day])
        #expect(state.active == [active.id])
    }

    @Test func movingReminderIntoPastCancelsOldDeadlineButNaturalExpiryDoesNot() {
        let calendar = Calendar(identifier: .gregorian)
        let day = calendar.startOfDay(for: Date(timeIntervalSince1970: 2_000_000_000))
        let now = day.addingTimeInterval(3600)
        let area = Area(name: "Area", type: .neutral)
        let moved = Todo(title: "Moved", area: area, scheduledDate: day,
                         scheduledTimeMinutes: 10, reminderEnabled: true, updatedAt: now)
        let due = Todo(title: "Due", area: area, scheduledDate: day,
                       scheduledTimeMinutes: 60, reminderEnabled: true, updatedAt: day)
        let state = TaskReminderPlan().serverStates(todos: [moved, due],
            previous: [moved.id, due.id], calendar: calendar, now: now)
        #expect(state.updatedAt == [moved.id: now])
        #expect(state.active.isEmpty)
    }

    @Test func serverRetryOccupiesOneSlotUntilExpiry() async {
        let center = FakeTaskCenter()
        let clock = Date(timeIntervalSince1970: 2_000_000_000)
        let item = request(date: clock.addingTimeInterval(-5))
        let event = RemoteNotificationEvent(identifier: item.identifier, version: UUID().uuidString,
            fireAt: item.fireDate.timeIntervalSince1970, title: item.title, body: item.body, badge: 0)
        center.requests[item.identifier] = PendingTaskNotification.reconcile(
            local: [], scheduled: [event], remoteEnabled: true).first
        let queued = (1...60).map { request(date: clock.addingTimeInterval(Double($0 * 60))) }
        var next: Date?
        let delivery = TaskReminderDelivery(center: center, now: { clock }, onRefillDeadline: { next = $0 })
        delivery.update(requests: queued, retainedTaskIDs: Set((queued + [item]).map(\.taskID)),
                        retainedRequests: queued + [item])
        await delivery.waitUntilIdle()
        #expect(center.requests[item.identifier] != nil)
        #expect(center.requests.count == 60)
        #expect(next == clock.addingTimeInterval(20))
    }

    @Test func updateReplacesTimeAndCancelsOnlyTaskNotifications() async {
        let center = FakeTaskCenter()
        let clock = Date(timeIntervalSince1970: 2_000_000_000)
        let delivery = TaskReminderDelivery(center: center, now: { clock })
        let old = request(date: clock.addingTimeInterval(60))
        center.requests["flow.focusFinished"] = PendingTaskNotification(identifier: "flow.focusFinished", reminder: nil)
        delivery.update(requests: [old], retainedTaskIDs: [old.taskID])
        await delivery.waitUntilIdle()
        let moved = TaskReminderRequest(taskID: old.taskID, title: old.title, body: old.body,
                                        fireDate: clock.addingTimeInterval(120))
        delivery.update(requests: [moved], retainedTaskIDs: [moved.taskID])
        await delivery.waitUntilIdle()
        #expect(center.requests[moved.identifier]?.reminder == moved)
        #expect(center.additions.count == 2)
        delivery.update(requests: [moved], retainedTaskIDs: [moved.taskID])
        await delivery.waitUntilIdle()
        #expect(center.additions.count == 2)
        center.delivered = [moved.identifier, "flow.breakFinished"]
        delivery.update(requests: [], retainedTaskIDs: [])
        await delivery.waitUntilIdle()
        #expect(center.requests.count == 1)
        #expect(center.requests["flow.focusFinished"] != nil)
        #expect(center.delivered == ["flow.breakFinished"])
    }

    @Test func noPermissionCancelsPendingWithoutRequestingAuthorization() async {
        let center = FakeTaskCenter()
        let clock = Date(timeIntervalSince1970: 2_000_000_000)
        let item = request(date: clock.addingTimeInterval(60))
        center.requests[item.identifier] = PendingTaskNotification(identifier: item.identifier, reminder: item)
        center.authorized = false
        let delivery = TaskReminderDelivery(center: center, now: { clock })
        delivery.update(requests: [item], retainedTaskIDs: [item.taskID])
        await delivery.waitUntilIdle()
        #expect(center.requests.isEmpty)
        #expect(center.additions.isEmpty)
        // The abstraction deliberately has no requestAuthorization operation.
    }

    @Test func completionDuringSuspendedAddWinsAndNextRefreshRetriesFailures() async {
        let center = FakeTaskCenter()
        let clock = Date(timeIntervalSince1970: 2_000_000_000)
        let item = request(date: clock.addingTimeInterval(60))
        let second = request(date: clock.addingTimeInterval(120))
        let delivery = TaskReminderDelivery(center: center, now: { clock })
        center.onAdd = { delivery.update(requests: [], retainedTaskIDs: []) }
        delivery.update(requests: [item, second], retainedTaskIDs: [item.taskID, second.taskID])
        await delivery.waitUntilIdle()
        #expect(center.requests.isEmpty)
        #expect(center.additions == [item])
        center.onAdd = nil
        center.shouldFail = true
        delivery.update(requests: [item], retainedTaskIDs: [item.taskID])
        await delivery.waitUntilIdle()
        #expect(center.requests.isEmpty)
        center.shouldFail = false
        delivery.update(requests: [item], retainedTaskIDs: [item.taskID])
        await delivery.waitUntilIdle()
        #expect(center.requests[item.identifier]?.reminder == item)
    }

    @Test func queueCapacityPreservesForeignNotificationsAndRejectsPastDates() async {
        let center = FakeTaskCenter()
        let clock = Date(timeIntervalSince1970: 2_000_000_000)
        for index in 0..<10 {
            let id = "foreign.\(index)"
            center.requests[id] = PendingTaskNotification(identifier: id, reminder: nil)
        }
        let items = (0..<70).map { request(date: clock.addingTimeInterval(Double($0 * 60))) }
        let delivery = TaskReminderDelivery(center: center, now: { clock })
        delivery.update(requests: items, retainedTaskIDs: Set(items.map(\.taskID)))
        await delivery.waitUntilIdle()
        #expect(center.requests.count == 64)
        #expect(center.additions.count == 54)
        #expect(center.requests[items[0].identifier] == nil)
        #expect(center.requests["foreign.9"] != nil)
    }

    @Test func deliveredPastReminderRemainsUntilTaskBecomesIneligible() async {
        let center = FakeTaskCenter()
        let item = request(date: .distantPast)
        center.delivered = [item.identifier]
        let delivery = TaskReminderDelivery(center: center)
        delivery.update(requests: [], retainedTaskIDs: [item.taskID])
        await delivery.waitUntilIdle()
        #expect(center.delivered == [item.identifier])
    }

    @Test func serverGraceSurvivesRefreshButExplicitPastRescheduleCancelsIt() async {
        let center = FakeTaskCenter()
        let clock = Date(timeIntervalSince1970: 2_000_000_000)
        let item = request(date: clock.addingTimeInterval(-5))
        center.requests[item.identifier] = PendingTaskNotification(identifier: item.identifier, reminder: item,
            fallbackFireDate: clock.addingTimeInterval(25))
        let delivery = TaskReminderDelivery(center: center, now: { clock })
        delivery.update(requests: [], retainedTaskIDs: [item.taskID], retainedRequests: [item])
        await delivery.waitUntilIdle()
        #expect(center.requests[item.identifier] != nil)
        let changed = TaskReminderRequest(taskID: item.taskID, title: item.title, body: item.body,
            fireDate: clock.addingTimeInterval(-60))
        delivery.update(requests: [], retainedTaskIDs: [item.taskID], retainedRequests: [changed])
        await delivery.waitUntilIdle()
        #expect(center.requests[item.identifier] == nil)
    }

    @Test func failedLocalWriteRequestsOneRetryAndSuccessfulPassStopsIt() async {
        let center = FakeTaskCenter()
        let clock = Date(timeIntervalSince1970: 2_000_000_000)
        let item = request(date: clock.addingTimeInterval(300))
        var deadlines: [Date?] = []
        let delivery = TaskReminderDelivery(center: center, now: { clock }, onRefillDeadline: { deadlines.append($0) })
        center.shouldFail = true
        delivery.update(requests: [item], retainedTaskIDs: [item.taskID])
        await delivery.waitUntilIdle()
        #expect(deadlines.count == 1)
        #expect(deadlines[0] == clock.addingTimeInterval(60))
        center.shouldFail = false
        delivery.update(requests: [item], retainedTaskIDs: [item.taskID])
        await delivery.waitUntilIdle()
        #expect(deadlines.count == 2)
        #expect(deadlines[1] == nil)
    }

    @Test func fullForeignQueueRefillsAtItsNextKnownRelease() async {
        let center = FakeTaskCenter()
        let clock = Date(timeIntervalSince1970: 2_000_000_000)
        let release = clock.addingTimeInterval(20)
        for index in 0..<64 {
            let id = "foreign.\(index)"
            center.requests[id] = PendingTaskNotification(identifier: id, reminder: nil, triggerFireDate: release)
        }
        let item = request(date: clock.addingTimeInterval(300))
        var deadline: Date?
        let delivery = TaskReminderDelivery(center: center, now: { clock }, onRefillDeadline: { deadline = $0 })
        delivery.update(requests: [item], retainedTaskIDs: [item.taskID])
        await delivery.waitUntilIdle()
        #expect(center.additions.isEmpty)
        #expect(deadline == release.addingTimeInterval(1))
        center.requests["foreign.0"] = nil
        delivery.update(requests: [item], retainedTaskIDs: [item.taskID])
        await delivery.waitUntilIdle()
        #expect(center.additions == [item])
        #expect(deadline == nil)
    }

    private func request(date: Date) -> TaskReminderRequest {
        TaskReminderRequest(taskID: UUID(), title: "Reminder", body: "Study", fireDate: date)
    }
}

@MainActor
private final class FakeTaskCenter: TaskNotificationCenter {
    var authorized = true
    var requests: [String: PendingTaskNotification] = [:]
    var delivered: [String] = []
    var additions: [TaskReminderRequest] = []
    var shouldFail = false
    var onAdd: (() -> Void)?
    func isAuthorized() async -> Bool { authorized }
    func pending() async -> [PendingTaskNotification] { Array(requests.values) }
    func deliveredIdentifiers() async -> [String] { delivered }
    func add(_ reminder: TaskReminderRequest) async throws {
        if shouldFail { throw Failure.expected }
        onAdd?()
        await Task.yield()
        requests[reminder.identifier] = PendingTaskNotification(identifier: reminder.identifier, reminder: reminder)
        additions.append(reminder)
    }
    func removePending(_ identifiers: [String]) { for id in identifiers { requests[id] = nil } }
    func removeDelivered(_ identifiers: [String]) { delivered.removeAll { identifiers.contains($0) } }
    enum Failure: Error { case expected }
}

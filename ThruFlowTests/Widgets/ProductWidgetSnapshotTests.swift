import CoreData
import SwiftData
import Foundation
import Testing
@testable import ThruFlow

@MainActor
struct ProductWidgetSnapshotTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    @Test func tasksSnapshotUsesTodayFilterAndDashboardOrdering() {
        let now = Date(timeIntervalSince1970: 5 * 86_400 + 12 * 3_600)
        let work = Area(
            name: "仕事",
            type: .neutral,
            symbolName: "💻",
            colorHex: "#34C759"
        )
        let medium = Todo(
            title: "Medium",
            area: work,
            measurement: .checkbox,
            priority: .medium,
            scheduledDate: now
        )
        let high = Todo(
            title: "High",
            area: work,
            measurement: .focusBlocks,
            priority: .high,
            plannedAmount: 2,
            focusDurationSeconds: 25 * 60,
            scheduledDate: now
        )
        let tomorrow = Todo(
            title: "Tomorrow",
            area: work,
            scheduledDate: now.addingTimeInterval(86_400)
        )

        let snapshot = ProductWidgetSnapshotBuilder(calendar: calendar).tasksSnapshot(
            todos: [medium, tomorrow, high],
            now: now
        )

        #expect(snapshot.date == calendar.startOfDay(for: now))
        #expect(snapshot.items.map(\.title) == ["High", "Medium"])
        #expect(snapshot.items[0].measurement == .focusBlocks)
        #expect(snapshot.items[0].progress == 0.5)
        #expect(snapshot.items[0].areaColorHex == "#34C759")
    }

    @Test func unnamedTaskSnapshotUsesProjectAndRetainsAreaEmoji() throws {
        let now = Date.now
        let area = Area(name: "Cloud", type: .neutral, symbolName: "☁️")
        let project = Project(name: "AWS", area: area)
        let todo = Todo(title: "", area: area, scheduledDate: now)
        todo.project = project
        let snapshot = ProductWidgetSnapshotBuilder(calendar: calendar).tasksSnapshot(todos: [todo], now: now)
        let item = try #require(snapshot.items.first)
        #expect(item.title == "AWS")
        #expect(item.areaSymbol == "☁️")
        #expect(todo.title.isEmpty)
    }

    @Test func dotsSnapshotUsesCanonical180DayFlowProjection() {
        let now = Date(timeIntervalSince1970: 200 * 86_400)
        let area = Area(
            name: "読書",
            type: .habit,
            symbolName: "📚",
            colorHex: "#AF52DE"
        )
        let flow = FlowSession(
            area: area,
            mode: .twentyFiveFive,
            phase: .completed,
            status: .completed,
            startedAt: now,
            plannedEndAt: now.addingTimeInterval(25 * 60),
            endedAt: now.addingTimeInterval(25 * 60),
            plannedFocusDurationSeconds: 25 * 60,
            actualFocusDurationSeconds: 25 * 60,
            plannedBreakDurationSeconds: 5 * 60
        )

        let snapshot = ProductWidgetSnapshotBuilder(calendar: calendar).dotsSnapshot(
            sessions: [flow],
            now: now
        )

        #expect(snapshot.days.count == 180)
        #expect(snapshot.days.last?.focusedSeconds == 25 * 60)
        #expect(snapshot.days.last?.mixedColorHex == "#AF52DE")
    }

    @Test func productWidgetStoreRoundTripsBothSnapshots() {
        let suiteName = "ProductWidgetSnapshotTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer {
            defaults.removePersistentDomain(forName: suiteName)
        }
        let store = ProductWidgetSnapshotStore(defaults: defaults)
        let tasks = TasksWidgetSnapshot(
            generatedAt: .now,
            date: .now,
            items: []
        )
        let dots = DotsWidgetSnapshot(
            generatedAt: .now,
            days: [
                DotsWidgetDaySnapshot(
                    date: .now,
                    focusedSeconds: 1_500,
                    mixedColorHex: "#007AFF"
                )
            ]
        )

        store.saveTasks(tasks)
        store.saveDots(dots)

        #expect(store.loadTasks() == tasks)
        #expect(store.loadDots() == dots)
    }

    @Test func taskWidgetItemKeepsLegacySnapshotKeys() throws {
        let item = TaskWidgetItemSnapshot(
            id: UUID(),
            title: "Task",
            areaSymbol: "💻",
            areaName: "Work",
            areaColorHex: "#007AFF",
            measurement: .checkbox,
            plannedAmount: 1,
            actualProgress: 0,
            focusedSeconds: 0,
            isCompleted: false
        )

        let encoded = try JSONEncoder().encode(item)
        let json = try #require(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )

        #expect(json["directionSymbol"] as? String == "💻")
        #expect(json["directionName"] as? String == "Work")
        #expect(json["directionColorHex"] as? String == "#007AFF")
        #expect(json["areaSymbol"] == nil)
        #expect(json["areaName"] == nil)
        #expect(json["areaColorHex"] == nil)
    }

    @Test func actorUsesScheduledCalendarDatesInsideTheConfiguredLogicalDay() async throws {
        let container = try makeContainer()
        var calendar = calendar
        calendar.timeZone = TimeZone(secondsFromGMT: 9 * 3_600)!
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 7, day: 3, hour: 2)))
        let today = calendar.date(byAdding: .day, value: -1, to: now)!
        let area = Area(name: "Work", type: .neutral)
        let project = Project(name: "Project", area: area)
        let task = Todo(title: "", area: area, priority: .high, scheduledDate: today)
        task.project = project
        container.mainContext.insert(area)
        container.mainContext.insert(project)
        container.mainContext.insert(task)
        container.mainContext.insert(Todo(title: "Next day", area: area, scheduledDate: now))
        container.mainContext.insert(Todo(title: "Undated", area: area))
        container.mainContext.insert(Todo(title: "Old", area: area, scheduledDate: today.addingTimeInterval(-86_400)))
        try container.mainContext.save()
        let snapshot = try await ProductWidgetProjectionActor.tasks(container: container, now: now,
            calendar: calendar, dayBoundary: AppDayBoundary(hour: 4))
        #expect(snapshot.date == calendar.startOfDay(for: today))
        #expect(snapshot.items.map(\.title) == ["Project"])
        #expect(task.title.isEmpty)
    }

    @Test func dotsActorKeepsRecentSegmentsOfOldParentsAndLegacyFocus() async throws {
        let container = try makeContainer()
        let now = Date(timeIntervalSince1970: 300 * 86_400 + 12 * 3_600)
        let area = Area(name: "Work", type: .neutral, colorHex: "#00FF00")
        container.mainContext.insert(area)
        func flow(_ start: Date, seconds: Int, status: FlowSessionStatus = .completed) -> FlowSession {
            let session = FlowSession(area: area, mode: .twentyFiveFive, phase: .completed, status: status,
                startedAt: start, plannedEndAt: start.addingTimeInterval(1_500),
                endedAt: start.addingTimeInterval(1_500), plannedFocusDurationSeconds: 1_500,
                actualFocusDurationSeconds: seconds, plannedBreakDurationSeconds: 300)
            container.mainContext.insert(session)
            return session
        }
        let oldParent = flow(now.addingTimeInterval(-200 * 86_400), seconds: 900)
        let recent = FlowSegment(session: oldParent, area: area, todo: nil, startedAt: now, startFocusSeconds: 0)
        recent.close(at: now.addingTimeInterval(600), totalFocusSeconds: 600)
        container.mainContext.insert(recent)
        let interrupted = flow(now, seconds: 500, status: .interrupted)
        let excluded = FlowSegment(session: interrupted, area: area, todo: nil, startedAt: now, startFocusSeconds: 0)
        excluded.close(at: now.addingTimeInterval(500), totalFocusSeconds: 500)
        container.mainContext.insert(excluded)
        _ = flow(now, seconds: 300)
        _ = flow(now.addingTimeInterval(-200 * 86_400), seconds: 2_000)
        try container.mainContext.save()
        let snapshot = try await ProductWidgetProjectionActor.dots(container: container, now: now,
            calendar: calendar, dayBoundary: .midnight)
        #expect(snapshot.days.count == 180)
        #expect(snapshot.days.last?.focusedSeconds == 900)
        #expect(snapshot.days.reduce(0) { $0 + $1.focusedSeconds } == 900)
    }

    @Test func revisionsInvalidateOnlyDependentWidgetsAndUnknownRemoteChanges() throws {
        let container = try makeContainer()
        let area = Area(name: "Work", type: .neutral)
        let todo = Todo(title: "Task", area: area)
        let project = Project(name: "Project", area: area)
        container.mainContext.insert(area)
        container.mainContext.insert(todo)
        container.mainContext.insert(project)
        try container.mainContext.save()
        var revisions = ProductWidgetSnapshotRevisions()
        func saved(_ identifiers: [PersistentIdentifier]) -> Notification {
            Notification(name: ModelContext.didSave, userInfo: [ModelContext.NotificationKey.updatedIdentifiers.rawValue: identifiers])
        }
        revisions.recordChange(saved([todo.persistentModelID]))
        #expect(revisions.tasks == 1 && revisions.dots == 0)
        revisions.recordChange(saved([project.persistentModelID]))
        #expect(revisions.tasks == 2 && revisions.dots == 0)
        revisions.recordChange(saved([]))
        #expect(revisions.tasks == 2 && revisions.dots == 0)
        revisions.recordChange(saved([area.persistentModelID]))
        #expect(revisions.tasks == 3 && revisions.dots == 1)
        revisions.recordChange(Notification(name: .NSPersistentStoreRemoteChange))
        #expect(revisions.tasks == 4 && revisions.dots == 2)
        revisions.recordChange(Notification(name: ModelContext.didSave))
        #expect(revisions.tasks == 5 && revisions.dots == 3)
    }

    @Test func supersededAndCancelledLoadsCannotPublishEvenWhenLoadIgnoresCancellation() async {
        let runner = ProductWidgetSnapshotRequestRunner()
        var continuation: CheckedContinuation<Int, Never>?
        var published: [Int] = []
        let stale = Task { @MainActor in
            await runner.run(delay: .zero) {
                await withCheckedContinuation { continuation = $0 }
            } publish: { published.append($0) }
        }
        while continuation == nil { await Task.yield() }
        await runner.run(delay: .zero, load: { 2 }, publish: { published.append($0) })
        continuation?.resume(returning: 1)
        await stale.value
        #expect(published == [2])
        continuation = nil
        let cancelled = Task { @MainActor in
            await runner.run(delay: .zero) {
                await withCheckedContinuation { continuation = $0 }
            } publish: { published.append($0) }
        }
        while continuation == nil { await Task.yield() }
        cancelled.cancel()
        continuation?.resume(returning: 3)
        await cancelled.value
        #expect(published == [2])
    }

    private func makeContainer() throws -> ModelContainer {
        let schema = AppModelContainerFactory.schema
        return try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        ])
    }

}

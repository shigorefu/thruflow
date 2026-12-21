//
//  FlowTests.swift
//  ThruFlowTests
//
//

import CoreData
import Foundation
import SwiftData
import Testing
import UserNotifications
@testable import ThruFlow

@MainActor
struct FlowTests {
    @Test func flowLabelsPreferProjectWithoutRenamingTask() throws {
        let area = Area(name: "Cloud", type: .neutral)
        let project = Project(name: " AWS ", area: area)
        let todo = Todo(title: " \n", area: area)
        todo.project = project
        #expect(TodoDisplay.flowTitle(for: todo) == "AWS")
        #expect(TodoDisplay.taskTitle(for: todo) == "AWS")
        #expect(TodoDisplay.taskPlaceholder(for: todo) == "AWS")
        #expect(TodoDisplay.flowPlaceholder(for: todo) == "AWS")
        #expect(TodoDisplay.flowContextName(for: todo) == "Cloud/AWS")
        #expect(todo.title == " \n")
        #expect(TodoDisplay.title(for: todo) == "(Cloud)")
        project.completedAt = .now
        #expect(TodoDisplay.flowTitle(for: todo) == "AWS")
        todo.title = " Practice "
        #expect(TodoDisplay.flowTitle(for: todo) == "Practice")
        #expect(TodoDisplay.flowPlaceholder(for: todo) == "AWS")
        project.name = " "
        todo.title = ""
        #expect(TodoDisplay.flowTitle(for: todo) == "(Cloud)")
        #expect(TodoDisplay.flowContextName(for: todo) == "Cloud")
        todo.project = nil
        #expect(TodoDisplay.flowTitle(for: todo) == "(Cloud)")
        #expect(TodoDisplay.flowContextName(for: nil, area: area) == "Cloud")
        let other = Area(name: "Other", type: .neutral)
        #expect(TodoDisplay.flowContextName(for: todo, area: other) == "Cloud")
    }

    @Test(arguments: ["", "Review"])
    func activeFlowPublishesProjectLabels(taskTitle: String) throws {
        let schema = Schema([Area.self, Project.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let container = try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        ])
        let context = container.mainContext
        let area = Area(name: "Cloud", type: .neutral)
        let project = Project(name: "AWS", area: area)
        let todo = Todo(title: taskTitle, area: area)
        todo.project = project
        context.insert(area)
        context.insert(project)
        context.insert(todo)
        let activities = TestLiveActivityService()
        let store = ActiveFlowStore(defaults: UserDefaults(suiteName: "FlowTests.\(UUID())")!,
                                    notifications: TestFlowNotificationService(), liveActivities: activities)
        store.start(area: area, todo: todo, modelContext: context)
        let content = try #require(activities.started.last)
        #expect(content.taskTitle == (taskTitle.isEmpty ? "AWS" : taskTitle))
        #expect(content.areaName == "Cloud/AWS")
        #expect(todo.title == taskTitle)
    }

    @Test func failedMemoRestoresRetainedSessionAndPreservesUnrelatedEdits() throws {
        let schema = Schema([Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let container = try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        ])
        let context = container.mainContext
        let area = Area(name: "AWS", type: .neutral)
        context.insert(area)
        let store = ActiveFlowStore(defaults: UserDefaults(suiteName: "FlowTests.\(UUID())")!,
                                    notifications: TestFlowNotificationService())
        let now = Date(timeIntervalSince1970: 300_000)
        #expect(store.selectPickerContext(area: area, todo: nil, modelContext: context, now: now))
        store.start(area: area, todo: try context.fetch(FetchDescriptor<Todo>()).first, modelContext: context, now: now)
        let session = try #require(store.activeSession)
        let todo = try #require(session.todo)
        let segment = try #require(session.resolvedSegments.first)
        try context.save()
        area.name = "Unrelated pending edit"
        let oldRevision = session.runtimeRevision
        let journal = EditorMutationJournal(modelContext: context)
        journal.capture(session)
        session.result = "Should not survive failure"
        session.complete(now: now.addingTimeInterval(600))
        segment.close(at: now.addingTimeInterval(600), totalFocusSeconds: 600)
        todo.title = "Changed title"
        todo.actualProgress = 10
        journal.restore(modelContext: context)
        #expect(session.result == nil)
        #expect(session.completedAt == nil)
        #expect(session.runtimeRevision == oldRevision)
        #expect(segment.endedAt == nil)
        #expect(segment.endFocusSeconds == nil)
        #expect(todo.title.isEmpty)
        #expect(todo.actualProgress == 0)
        #expect(area.name == "Unrelated pending edit")
    }

    @Test func areaPickerCreatesAnUntitledTaskForTheConfiguredDay() throws {
        let schema = Schema([Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let container = try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        ])
        let context = container.mainContext
        let area = Area(name: "AWS", type: .habit)
        context.insert(area)
        let store = ActiveFlowStore(defaults: UserDefaults(suiteName: "FlowTests.\(UUID())")!,
                                    notifications: TestFlowNotificationService())
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = calendar.date(from: DateComponents(year: 2026, month: 10, day: 6, hour: 2))!
        let boundary = AppDayBoundary(hour: 4)
        #expect(store.selectPickerContext(area: area, todo: nil, modelContext: context,
                                         now: now, calendar: calendar, dayBoundary: boundary))
        let todos = try context.fetch(FetchDescriptor<Todo>())
        let todo = try #require(todos.first)
        #expect(todos.count == 1)
        #expect(todo.title.isEmpty)
        #expect(todo.area?.id == area.id)
        #expect(!todo.isHabitOccurrence)
        #expect(todo.measurement == .checkbox)
        #expect(TodayTodoFilter(calendar: calendar, dayBoundary: boundary).includes(todo, now: now))
        #expect(TodoDisplay.title(for: todo) == "(AWS)")
        #expect(store.selectedTodoID == todo.id)
        // Picking the actual task and starting it must reuse its identity.
        #expect(store.selectPickerContext(area: area, todo: todo, modelContext: context, now: now))
        store.start(area: area, todo: todo, modelContext: context, now: now)
        #expect(try context.fetchCount(FetchDescriptor<Todo>()) == 1)
        #expect(store.activeSession?.todo?.id == todo.id)
        #expect(store.activeSession?.resolvedSegments.first?.todo?.id == todo.id)
    }

    @Test(arguments: [false, true])
    func flowMemoSavesTaskNameAndResultTogether(startRest: Bool) throws {
        let schema = Schema([Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let container = try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        ])
        let context = container.mainContext
        let area = Area(name: "仕事", type: .neutral)
        context.insert(area)
        let project = Project(name: "AWS", area: area)
        context.insert(project)
        let store = ActiveFlowStore(defaults: UserDefaults(suiteName: "FlowTests.\(UUID())")!,
                                    notifications: TestFlowNotificationService())
        let now = Date(timeIntervalSince1970: 300_000)
        #expect(store.selectPickerContext(area: area, todo: nil, modelContext: context, now: now))
        let todo = try #require(context.fetch(FetchDescriptor<Todo>()).first)
        store.start(area: area, todo: todo, modelContext: context, now: now)
        let session = try #require(store.activeSession)
        let end = now.addingTimeInterval(25 * 60)
        if startRest {
            store.requestBreakMemo(modelContext: context, now: end)
            #expect(store.completeBreakMemo("  APIを実装  ", taskTitle: "  模擬試験  ", taskProject: project,
                                           modelContext: context, now: end))
            #expect(store.isBreakPhase)
        } else {
            store.stop(modelContext: context, now: end)
            #expect(store.completeResult("  APIを実装  ", taskTitle: "  模擬試験  ", taskProject: project,
                                        modelContext: context, now: end))
            #expect(store.activeSession == nil)
        }
        #expect(todo.project?.id == project.id)
        let savedTask = try #require(try ModelContext(container).fetch(FetchDescriptor<Todo>()).first)
        #expect(savedTask.project?.id == project.id)
        #expect(todo.title == "模擬試験")
        #expect(todo.notes == "APIを実装")
        #expect(session.result == "APIを実装")
        #expect(session.todo?.id == todo.id)
        #expect(!todo.isCompleted)
        #expect(try context.fetchCount(FetchDescriptor<Todo>()) == 1)
    }

    @Test(arguments: [false, true])
    func staleMemoProjectDoesNotPartiallySaveTitleOrMemo(startRest: Bool) throws {
        let schema = Schema([Area.self, Project.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let container = try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        ])
        let context = container.mainContext
        let area = Area(name: "Cloud", type: .neutral)
        let project = Project(name: "AWS", area: area)
        let todo = Todo(title: "Original", notes: "Original memo", area: area, habitOccurrence: false)
        context.insert(area); context.insert(project); context.insert(todo)
        let store = ActiveFlowStore(defaults: UserDefaults(suiteName: "FlowTests.\(UUID())")!,
                                    notifications: TestFlowNotificationService())
        let now = Date(timeIntervalSince1970: 300_000)
        store.start(area: area, todo: todo, modelContext: context, now: now)
        let end = now.addingTimeInterval(25 * 60)
        if startRest { store.requestBreakMemo(modelContext: context, now: end) }
        else { store.stop(modelContext: context, now: end) }
        project.completedAt = end
        try context.save()
        let saved = startRest
            ? store.completeBreakMemo("Changed", taskTitle: "Changed", taskProject: project, modelContext: context, now: end)
            : store.completeResult("Changed", taskTitle: "Changed", taskProject: project, modelContext: context, now: end)
        #expect(!saved)
        #expect(todo.title == "Original")
        #expect(todo.notes == "Original memo")
        #expect(todo.project == nil)
        #expect(store.activeSession?.result == nil)
        #expect(startRest ? store.isAwaitingBreakMemo : store.timerState?.phase == .awaitingResult)
    }

    @Test func memoProjectChoicesRespectAreaHabitAndExistingAssignment() throws {
        let area = Area(name: "Cloud", type: .habit)
        let other = Area(name: "Other", type: .neutral)
        let available = Project(name: "AWS", area: area)
        let wrongArea = Project(name: "Wrong", area: other)
        let completed = Project(name: "Done", area: area, completedAt: .now)
        let todo = Todo(title: "Manual", area: area, habitOccurrence: false)
        let projects = [wrongArea, available, completed]
        #expect(FlowMemoProjectPolicy.choices(for: todo, projects: projects).map(\.id) == [available.id])
        #expect(throws: TodoValidationError.projectAreaMismatch) {
            try FlowMemoProjectPolicy.validate(wrongArea, for: todo)
        }
        todo.habitOccurrence = true
        #expect(FlowMemoProjectPolicy.choices(for: todo, projects: projects).isEmpty)
        #expect(throws: TodoValidationError.unavailableProject) {
            try FlowMemoProjectPolicy.validate(available, for: todo)
        }
        todo.habitOccurrence = false
        todo.project = completed
        #expect(FlowMemoProjectPolicy.choices(for: todo, projects: projects).isEmpty)
        try FlowMemoProjectPolicy.validate(nil, for: todo)
        try FlowMemoProjectPolicy.validate(available, for: todo)
        #expect(todo.project?.id == completed.id)
        todo.project = nil
        area.archivedAt = .now
        #expect(FlowMemoProjectPolicy.choices(for: todo, projects: projects).isEmpty)
    }

    @Test func areaChoiceDuringFocusCreatesLinkedTaskWithoutRestartingTimer() throws {
        let schema = Schema([Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let container = try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        ])
        let context = container.mainContext
        let first = Area(name: "最初", type: .neutral)
        let second = Area(name: "次", type: .habit)
        context.insert(first)
        context.insert(second)
        let original = Todo(title: "Existing", area: first)
        context.insert(original)
        let store = ActiveFlowStore(defaults: UserDefaults(suiteName: "FlowTests.\(UUID())")!,
                                    notifications: TestFlowNotificationService())
        let now = Date(timeIntervalSince1970: 400_000)
        store.start(area: first, todo: original, modelContext: context, now: now)
        let session = try #require(store.activeSession)
        let deadline = store.timerState?.plannedEndAt
        #expect(store.selectPickerContext(area: second, todo: nil, modelContext: context,
                                         now: now.addingTimeInterval(120)))
        #expect(store.pendingTaskSwitch != nil)
        #expect(session.todo?.id == original.id)
        #expect(try context.fetchCount(FetchDescriptor<Todo>()) == 1)
        #expect(store.completeTaskSwitchMemo(nil, modelContext: context, now: now.addingTimeInterval(150)))
        let created = try #require(session.todo)
        #expect(created.id != original.id)
        #expect(created.title.isEmpty)
        #expect(!created.isHabitOccurrence)
        #expect(session.resolvedSegments.count == 2)
        let segments = session.resolvedSegments.sorted { $0.startFocusSeconds < $1.startFocusSeconds }
        #expect(segments.first?.todo?.id == original.id)
        #expect(segments.last?.todo?.id == created.id)
        #expect(store.timerState?.plannedEndAt == deadline)
        let end = now.addingTimeInterval(300)
        store.requestBreakMemo(modelContext: context, now: end)
        store.cancelBreakMemo()
        #expect(created.title.isEmpty)
        store.requestBreakMemo(modelContext: context, now: end)
        #expect(store.completeBreakMemo(nil, taskTitle: "New task", modelContext: context, now: end))
        #expect(created.title == "New task")
        #expect(original.title == "Existing")
    }

    @Test func taskSwitchMemoKeepsTimerOnOldTaskUntilSave() throws {
        let schema = Schema([Area.self, Todo.self, Project.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let container = try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        ])
        let context = container.mainContext
        let area = Area(name: "Cloud", type: .neutral)
        let project = Project(name: "AWS", area: area)
        let old = Todo(title: "", area: area)
        let next = Todo(title: "Next", area: area)
        context.insert(area); context.insert(project); context.insert(old); context.insert(next)
        let store = ActiveFlowStore(defaults: UserDefaults(suiteName: "FlowTests.\(UUID())")!,
                                    notifications: TestFlowNotificationService())
        let start = Date(timeIntervalSince1970: 400_000)
        store.configure(area: area, todo: old)
        store.start(area: area, todo: old, modelContext: context, now: start)
        let session = try #require(store.activeSession)
        let deadline = store.timerState?.plannedEndAt
        #expect(store.selectPickerContext(area: area, todo: next, modelContext: context, now: start.addingTimeInterval(120)))
        #expect(store.memoTodo?.id == old.id)
        #expect(store.selectedTodoID == old.id)
        #expect(session.resolvedSegments.count == 1)
        #expect(store.phase == .focusing)
        #expect(!store.selectPickerContext(area: area, todo: nil, modelContext: context))
        #expect(store.completeTaskSwitchMemo("Finished first part", taskTitle: "First", taskProject: project,
                                           modelContext: context, now: start.addingTimeInterval(200)))
        #expect(store.pendingTaskSwitch == nil)
        #expect(store.phase == .focusing)
        #expect(store.timerState?.plannedEndAt == deadline)
        #expect(store.selectedTodoID == next.id)
        #expect(old.title == "First")
        #expect(old.notes == "Finished first part")
        #expect(old.project?.id == project.id)
        #expect(next.title == "Next")
        #expect(next.notes == nil)
        #expect(next.project == nil)
        #expect(session.result == nil)
        #expect(session.resolvedSegments.first(where: { $0.todo?.id == old.id })?.endFocusSeconds == 200)
    }

    @Test func cancelledAndInvalidTaskSwitchMemoKeepsOldContext() throws {
        let schema = Schema([Area.self, Todo.self, Project.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let container = try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        ])
        let context = container.mainContext
        let area = Area(name: "First", type: .neutral)
        let otherArea = Area(name: "Other", type: .neutral)
        let invalidProject = Project(name: "Other project", area: otherArea)
        let old = Todo(title: "Old", area: area)
        context.insert(area); context.insert(otherArea); context.insert(invalidProject); context.insert(old)
        let store = ActiveFlowStore(defaults: UserDefaults(suiteName: "FlowTests.\(UUID())")!,
                                    notifications: TestFlowNotificationService())
        let now = Date(timeIntervalSince1970: 400_000)
        store.start(area: area, todo: old, modelContext: context, now: now)
        #expect(store.selectPickerContext(area: area, todo: old, modelContext: context, now: now))
        #expect(store.pendingTaskSwitch == nil)
        #expect(store.selectPickerContext(area: otherArea, todo: nil, modelContext: context, now: now.addingTimeInterval(120)))
        #expect(!store.completeTaskSwitchMemo("Wrong", taskTitle: "Changed", taskProject: invalidProject,
                                            modelContext: context, now: now.addingTimeInterval(120)))
        #expect(store.pendingTaskSwitch != nil)
        #expect(old.title == "Old")
        #expect(old.notes == nil)
        store.cancelTaskSwitchMemo()
        #expect(store.pendingTaskSwitch == nil)
        #expect(store.selectedTodoID == old.id)
        #expect(store.phase == .focusing)
        #expect(try context.fetchCount(FetchDescriptor<Todo>()) == 1)
        #expect(store.selectPickerContext(area: otherArea, todo: nil, modelContext: context, now: now.addingTimeInterval(120)))
        store.stop(modelContext: context, now: now.addingTimeInterval(120))
        #expect(store.pendingTaskSwitch == nil)
        #expect(!store.completeTaskSwitchMemo("Stale", modelContext: context))
        #expect(old.notes == nil)
    }

    @Test func pausedRestDoesNotRequestTaskSwitchMemo() throws {
        let schema = Schema([Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let container = try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        ])
        let context = container.mainContext
        let area = Area(name: "Cloud", type: .neutral)
        let old = Todo(title: "Old", area: area)
        let next = Todo(title: "Next", area: area)
        context.insert(area); context.insert(old); context.insert(next)
        let store = ActiveFlowStore(defaults: UserDefaults(suiteName: "FlowTests.\(UUID())")!,
                                    notifications: TestFlowNotificationService())
        let now = Date(timeIntervalSince1970: 400_000)
        store.configure(area: area, todo: old)
        store.start(area: area, todo: old, modelContext: context, now: now)
        store.startBreak(modelContext: context, now: now.addingTimeInterval(120))
        store.pause(modelContext: context, now: now.addingTimeInterval(130))
        #expect(store.isBreakPhase)
        #expect(store.selectPickerContext(area: area, todo: next, modelContext: context, now: now.addingTimeInterval(140)))
        #expect(store.pendingTaskSwitch == nil)
    }

    @Test func emptyMemoKeepsExistingTaskNoteAndAllowsUnnamedTask() throws {
        let schema = Schema([Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let container = try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        ])
        let context = container.mainContext
        let area = Area(name: "仕事", type: .neutral)
        context.insert(area)
        let todo = Todo(title: "Old title", notes: "Keep this note", area: area)
        context.insert(todo)
        let store = ActiveFlowStore(defaults: UserDefaults(suiteName: "FlowTests.\(UUID())")!,
                                    notifications: TestFlowNotificationService())
        let now = Date(timeIntervalSince1970: 500_000)
        store.start(area: area, todo: todo, modelContext: context, now: now)
        store.stop(modelContext: context, now: now.addingTimeInterval(120))
        store.cancelResultMemo(modelContext: context, now: now.addingTimeInterval(121))
        #expect(todo.title == "Old title")
        store.stop(modelContext: context, now: now.addingTimeInterval(180))
        #expect(store.completeResult(nil, taskTitle: "  ", modelContext: context, now: now.addingTimeInterval(180)))
        #expect(todo.title.isEmpty)
        #expect(todo.notes == "Keep this note")
    }

    @Test @MainActor func timerPrimaryControlUsesSemanticPhaseColors() {
        #expect(FlowTimerPrimaryTintRole(phase: .focusing, isFocusOvertime: false) == .area)
        #expect(FlowTimerPrimaryTintRole(phase: .focusing, isFocusOvertime: true) == .area)
        #expect(FlowTimerPrimaryTintRole(phase: .paused, isFocusOvertime: false) == .paused)
        #expect(FlowTimerPrimaryTintRole(phase: .breakTime, isFocusOvertime: false) == .breakTime)
    }

    @Test @MainActor func sprintUsesNewRawValueAndReadsLegacyPersistenceValue() throws {
        #expect(FlowMode.sprint.rawValue == "sprint")
        #expect(FlowMode.persistedMode(rawValue: "sprint") == .sprint)
        #expect(FlowMode.persistedMode(rawValue: "twelveThree") == .sprint)

        let legacyData = Data("\"twelveThree\"".utf8)
        #expect(try JSONDecoder().decode(FlowMode.self, from: legacyData) == .sprint)
        #expect(String(decoding: try JSONEncoder().encode(FlowMode.sprint), as: UTF8.self) == "\"sprint\"")
    }

    @Test func blockDisplayUsesProductValues() {
        #expect(BlockUnit.displayText(forFocusedSeconds: 11 * 60) == String(localized: "0 Block"))
        #expect(BlockUnit.displayText(forFocusedSeconds: 12 * 60) == String(localized: "0.5 Block"))
        #expect(BlockUnit.displayText(forFocusedSeconds: 24 * 60) == String(localized: "1 Block"))
        #expect(BlockUnit.displayText(forFocusedSeconds: 25 * 60) == String(localized: "1 Block"))
        #expect(
            BlockUnit.displayText(forFocusedSeconds: 37 * 60) ==
                String(localized: "\(1.5, format: .number.precision(.fractionLength(0...1))) Blocks")
        )
        #expect(BlockUnit.displayText(forFocusedSeconds: 50 * 60) == String(localized: "\(2) Blocks"))
    }

    @Test func blockCalculationUsesHalfBlockUnits() {
        let focusSeconds = 25 * 60
        let breakSeconds = 5 * 60

        #expect(BlockUnit.blocks(forFocusedSeconds: focusSeconds) == 1)
        #expect(BlockUnit.blocks(forFocusedSeconds: focusSeconds + breakSeconds) == 1)
    }

    @Test func seriesContinuationWindowIsOneAndAHalfTimesThePlannedBreak() {
        #expect(FlowSeriesPolicy.continuationWindow(forPlannedBreakSeconds: 3 * 60) == 4 * 60 + 30)
        #expect(FlowSeriesPolicy.continuationWindow(forPlannedBreakSeconds: 5 * 60) == 7 * 60 + 30)
        #expect(FlowSeriesPolicy.continuationWindow(forPlannedBreakSeconds: 10 * 60) == 15 * 60)
        #expect(FlowSeriesPolicy.continuationWindow(forPlannedBreakSeconds: 20 * 60) == 30 * 60)
    }

    @Test func restRecommendationScalesWithFocusAndCapsAtThirtyMinutes() {
        let policy = FlowSeriesPolicy()
        for (focus, rest, isLong) in [(12, 3, false), (25, 5, false), (50, 10, false),
                                      (75, 15, false), (100, 20, true), (125, 25, true),
                                      (150, 30, true), (250, 30, true)] {
            #expect(policy.recommendation(after: [.init(focusedSeconds: focus * 60)]) ==
                .init(durationSeconds: rest * 60, isLong: isLong))
        }
        #expect(!policy.recommendation(after: [.init(focusedSeconds: 95 * 60)]).isLong)
        #expect(policy.recommendation(after: [.init(focusedSeconds: 96 * 60)]).isLong)
    }

    @Test func skippedAndPartialLongRestCarryForwardUntilActuallyPaid() {
        let policy = FlowSeriesPolicy()
        #expect(policy.recommendation(after: [
            .init(focusedSeconds: 100 * 60), .init(focusedSeconds: 25 * 60)
        ]) == .init(durationSeconds: 25 * 60, isLong: true))
        #expect(policy.recommendation(after: [
            .init(focusedSeconds: 100 * 60, restedSeconds: 5 * 60),
            .init(focusedSeconds: 25 * 60)
        ]) == .init(durationSeconds: 20 * 60, isLong: true))
        #expect(policy.recommendation(after: [
            .init(focusedSeconds: 100 * 60, restedSeconds: 5 * 60),
            .init(focusedSeconds: 25 * 60, restedSeconds: 10 * 60),
            .init(focusedSeconds: 25 * 60)
        ]) == .init(durationSeconds: 15 * 60, isLong: true))
    }

    @Test func fullLongRestResetsCycleAtActualFocusTotal() {
        let policy = FlowSeriesPolicy()
        // A completed long rest after five Blocks resets from five, not the old multiple of four.
        #expect(policy.recommendation(after: [
            .init(focusedSeconds: 125 * 60, restedSeconds: 25 * 60),
            .init(focusedSeconds: 25 * 60, restedSeconds: 5 * 60),
            .init(focusedSeconds: 25 * 60, restedSeconds: 5 * 60),
            .init(focusedSeconds: 25 * 60)
        ]) == .init(durationSeconds: 5 * 60, isLong: false))
        #expect(policy.recommendation(after: [
            .init(focusedSeconds: 125 * 60, restedSeconds: 25 * 60),
            .init(focusedSeconds: 100 * 60)
        ]) == .init(durationSeconds: 20 * 60, isLong: true))
    }

    @Test func shortRestsDoNotReduceLongRestAndSkippedShortRestsAccumulate() {
        let policy = FlowSeriesPolicy()
        #expect(policy.recommendation(after: [
            .init(focusedSeconds: 25 * 60, restedSeconds: 5 * 60),
            .init(focusedSeconds: 25 * 60, restedSeconds: 5 * 60),
            .init(focusedSeconds: 25 * 60, restedSeconds: 5 * 60),
            .init(focusedSeconds: 25 * 60)
        ]) == .init(durationSeconds: 20 * 60, isLong: true))
        #expect(policy.recommendation(after: [
            .init(focusedSeconds: 25 * 60), .init(focusedSeconds: 25 * 60)
        ]) == .init(durationSeconds: 10 * 60, isLong: false))
        #expect(policy.recommendation(after: [
            .init(focusedSeconds: 12 * 60, restedSeconds: 3 * 60),
            .init(focusedSeconds: 12 * 60)
        ]) == .init(durationSeconds: 3 * 60, isLong: false))
    }

    @Test(arguments: [0, 5, 15, 20])
    func nextFlowUsesActualLongRestAndRestoresItsIdentity(restMinutes: Int) throws {
        let schema = Schema([Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext
        let area = Area(name: "休憩テスト", type: .neutral)
        context.insert(area)
        let defaults = UserDefaults(suiteName: "FlowTests.\(UUID().uuidString)")!
        let store = ActiveFlowStore(defaults: defaults, notifications: TestFlowNotificationService())
        var now = Date(timeIntervalSince1970: 30_000)
        store.configure(area: area, todo: nil, mode: .twentyFiveFive)
        store.start(area: area, todo: nil, modelContext: context, now: now)
        for block in 1...4 {
            now = now.addingTimeInterval(25 * 60)
            store.startBreak(modelContext: context, now: now)
            #expect(store.timerState?.plannedBreakDurationSeconds == (block == 4 ? 20 : 5) * 60)
            if block < 4 {
                now = now.addingTimeInterval(5 * 60)
                store.startNextFlow(area: area, todo: nil, modelContext: context, now: now)
            }
        }
        // Recreate the store to ensure the calculation depends on persisted history.
        let restored = ActiveFlowStore(defaults: defaults, notifications: TestFlowNotificationService())
        restored.synchronizeFromPersistence(modelContext: context, now: now)
        now = now.addingTimeInterval(TimeInterval(restMinutes * 60))
        restored.startNextFlow(area: area, todo: nil, modelContext: context, now: now)
        now = now.addingTimeInterval(25 * 60)
        restored.startBreak(modelContext: context, now: now)
        let expectedMinutes = restMinutes == 20 ? 5 : 25 - restMinutes
        #expect(restored.timerState?.plannedBreakDurationSeconds == expectedMinutes * 60)
        #expect(restored.timerState?.isLongBreak == (restMinutes < 20))
        let restoredAgain = ActiveFlowStore(defaults: defaults, notifications: TestFlowNotificationService())
        restoredAgain.synchronizeFromPersistence(modelContext: context, now: now)
        #expect(restoredAgain.timerState?.isLongBreak == (restMinutes < 20))
        #expect(restoredAgain.timerState?.plannedBreakDurationSeconds == expectedMinutes * 60)
    }

    @Test func skippingShortRestBetweenTwoFlowsGivesTenMinutes() throws {
        let schema = Schema([Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext
        let area = Area(name: "連続集中", type: .neutral)
        context.insert(area)
        let defaults = UserDefaults(suiteName: "FlowTests.\(UUID().uuidString)")!
        let store = ActiveFlowStore(defaults: defaults, notifications: TestFlowNotificationService())
        let start = Date(timeIntervalSince1970: 50_000)
        store.configure(area: area, todo: nil, mode: .twentyFiveFive)
        store.start(area: area, todo: nil, modelContext: context, now: start)
        let firstEnd = start.addingTimeInterval(25 * 60)
        store.startBreak(modelContext: context, now: firstEnd)
        store.startNextFlow(area: area, todo: nil, modelContext: context, now: firstEnd)
        store.startBreak(modelContext: context, now: firstEnd.addingTimeInterval(25 * 60))
        #expect(store.timerState?.plannedBreakDurationSeconds == 10 * 60)
        #expect(store.timerState?.isLongBreak == false)
    }

    @Test func partiallyPaidLongRestKeepsLongIdentityBelowTwentyMinutes() {
        let policy = FlowSeriesPolicy()
        let recommendation = policy.recommendation(after: [
            .init(focusedSeconds: 100 * 60, restedSeconds: 15 * 60),
            .init(focusedSeconds: 25 * 60)
        ])
        #expect(recommendation == .init(durationSeconds: 10 * 60, isLong: true))
        let engine = FlowTimerEngine()
        let start = Date(timeIntervalSince1970: 40_000)
        let rest = engine.startBreak(engine.start(mode: .twentyFiveFive, now: start),
                                     now: start.addingTimeInterval(25 * 60),
                                     plannedBreakDurationSeconds: recommendation.durationSeconds,
                                     isLongBreak: recommendation.isLong)
        #expect(rest.isLongBreak)
    }

    @Test func timerStartPauseResumeAndFinishUseAbsoluteDates() {
        let engine = FlowTimerEngine()
        let start = Date(timeIntervalSince1970: 1_000)
        let pausedAt = start.addingTimeInterval(5 * 60)
        let resumedAt = pausedAt.addingTimeInterval(2 * 60)
        let finishedAt = resumedAt.addingTimeInterval(7 * 60)

        let initial = engine.start(mode: .twentyFiveFive, now: start)
        let paused = engine.pause(initial, now: pausedAt)
        let resumed = engine.resume(paused, now: resumedAt)
        let finished = engine.finish(resumed, now: finishedAt)

        #expect(paused.phase == .paused)
        #expect(resumed.phase == .focusing)
        #expect(resumed.accumulatedPauseDurationSeconds == 2 * 60)
        #expect(engine.remainingSeconds(for: resumed, now: resumedAt) == 20 * 60)
        #expect(finished.phase == .awaitingResult)
        #expect(finished.actualFocusDurationSeconds == 12 * 60)
        #expect(engine.remainingSeconds(for: finished, now: finishedAt) == 0)
    }

    @Test func focusUnderOneMinuteIsNotCredited() {
        let engine = FlowTimerEngine()
        let start = Date(timeIntervalSince1970: 1_500)

        let initial = engine.start(mode: .twentyFiveFive, now: start)
        let finishedTooSoon = engine.finish(initial, now: start.addingTimeInterval(59))
        let finishedAtThreshold = engine.finish(initial, now: start.addingTimeInterval(60))
        let breakTooSoon = engine.startBreak(initial, now: start.addingTimeInterval(59))

        #expect(finishedTooSoon.actualFocusDurationSeconds == 0)
        #expect(finishedAtThreshold.actualFocusDurationSeconds == 60)
        #expect(breakTooSoon.actualFocusDurationSeconds == 0)
    }

    @Test func timerRestoresFromBackgroundWithoutAutoStartingBreak() {
        let engine = FlowTimerEngine()
        let start = Date(timeIntervalSince1970: 2_000)
        let restoredAt = start.addingTimeInterval(26 * 60)

        let initial = engine.start(mode: .twentyFiveFive, now: start)
        let restored = engine.advanceIfNeeded(initial, now: restoredAt)

        #expect(restored.phase == .focusing)
        #expect(restored.actualFocusDurationSeconds == nil)
        #expect(engine.remainingSeconds(for: restored, now: restoredAt) == -60)
        #expect(engine.actualFocusDuration(for: restored, now: restoredAt) == 26 * 60)
    }

    @Test func manualBreakBeforeTwentyFourMinutesUsesShortBreak() {
        let engine = FlowTimerEngine()
        let start = Date(timeIntervalSince1970: 2_500)
        let breakStartedAt = start.addingTimeInterval(23 * 60)

        let initial = engine.start(mode: .twentyFiveFive, now: start)
        let breakState = engine.startBreak(initial, now: breakStartedAt)

        #expect(breakState.phase == .breakTime)
        #expect(breakState.actualFocusDurationSeconds == 23 * 60)
        #expect(breakState.plannedBreakDurationSeconds == 3 * 60)
        #expect(engine.remainingSeconds(for: breakState, now: breakStartedAt) == 3 * 60)
    }

    @Test func manualBreakAtTwentyFourMinutesCountsAsTwentyFiveFive() {
        let engine = FlowTimerEngine()
        let start = Date(timeIntervalSince1970: 2_600)
        let breakStartedAt = start.addingTimeInterval(24 * 60)

        let initial = engine.start(mode: .twentyFiveFive, now: start)
        let breakState = engine.startBreak(initial, now: breakStartedAt)

        #expect(breakState.phase == .breakTime)
        #expect(breakState.actualFocusDurationSeconds == 25 * 60)
        #expect(breakState.plannedBreakDurationSeconds == 5 * 60)
        #expect(engine.remainingSeconds(for: breakState, now: breakStartedAt.addingTimeInterval(6 * 60)) == -60)
    }

    @Test func manualBreakAfterThresholdKeepsActualOvertimeFocus() {
        let engine = FlowTimerEngine()
        let start = Date(timeIntervalSince1970: 2_700)
        let breakStartedAt = start.addingTimeInterval(35 * 60)

        let initial = engine.start(mode: .twentyFiveFive, now: start)
        let breakState = engine.startBreak(initial, now: breakStartedAt)

        #expect(breakState.phase == .breakTime)
        #expect(breakState.actualFocusDurationSeconds == 35 * 60)
        #expect(breakState.plannedBreakDurationSeconds == 5 * 60)
    }

    @Test func manualBreakAtFortyNineMinutesCountsAsFiftyTen() {
        let engine = FlowTimerEngine()
        let start = Date(timeIntervalSince1970: 2_800)
        let breakStartedAt = start.addingTimeInterval(49 * 60)

        let initial = engine.start(mode: .twentyFiveFive, now: start)
        let breakState = engine.startBreak(initial, now: breakStartedAt)

        #expect(breakState.phase == .breakTime)
        #expect(breakState.mode == .twentyFiveFive)
        #expect(breakState.actualFocusDurationSeconds == 50 * 60)
        #expect(breakState.plannedBreakDurationSeconds == 10 * 60)
    }

    @Test func adaptiveExtendsOneTimerStateThroughTwelveTwentyFiveFifty() {
        let engine = FlowTimerEngine()
        let start = Date(timeIntervalSince1970: 3_000)

        let initial = engine.start(mode: .adaptive, now: start)
        let firstDecision = engine.advanceIfNeeded(initial, now: start.addingTimeInterval(12 * 60))
        let extendedTo25 = engine.extendAdaptive(firstDecision, now: start.addingTimeInterval(12 * 60))
        let secondDecision = engine.advanceIfNeeded(extendedTo25, now: start.addingTimeInterval(25 * 60))
        let extendedTo50 = engine.extendAdaptive(secondDecision, now: start.addingTimeInterval(25 * 60))

        #expect(initial.plannedFocusDurationSeconds == 12 * 60)
        #expect(firstDecision.phase == .awaitingExtensionDecision)
        #expect(extendedTo25.plannedFocusDurationSeconds == 25 * 60)
        #expect(secondDecision.phase == .awaitingExtensionDecision)
        #expect(extendedTo50.plannedFocusDurationSeconds == 50 * 60)
        #expect(extendedTo50.mode == .adaptive)
    }

    @Test func focusProgressStaysAttachedToItsAreaAndTodo() {
        let reading = Area(
            name: "読書",
            type: .habit,
            goalTarget: 1,
            goalPeriod: .daily,
            goalUnit: .focusBlocks,
            goalSchedule: .everyDay
        )
        let anki = Area(
            name: "Anki",
            type: .habit,
            goalTarget: 1,
            goalPeriod: .daily,
            goalUnit: .focusBlocks,
            goalSchedule: .everyDay
        )
        let readingTodo = Todo(title: "第8章", area: reading, measurement: .focusBlocks, plannedAmount: 1)
        let ankiTodo = Todo(title: "復習", area: anki, measurement: .focusBlocks, plannedAmount: 1)
        let calculator = FlowProgressCalculator()

        calculator.applyFocusDuration(seconds: 12 * 60, area: reading, todo: readingTodo)
        calculator.applyFocusDuration(seconds: 13 * 60, area: anki, todo: ankiTodo)

        #expect(reading.recordedFocusSeconds == 12 * 60)
        #expect(anki.recordedFocusSeconds == 13 * 60)
        #expect(readingTodo.recordedFocusSeconds == 12 * 60)
        #expect(ankiTodo.recordedFocusSeconds == 13 * 60)
        #expect(readingTodo.actualProgress == 0)
        #expect(ankiTodo.actualProgress == 0)
    }

    @Test func todoReceivesFullBlockAfterAccumulatedFocusMinutesReachTwentyFive() {
        let area = Area(
            name: "仕事",
            type: .neutral,
            goalTarget: 2,
            goalPeriod: .daily,
            goalUnit: .focusBlocks,
            goalSchedule: .everyDay
        )
        let todo = Todo(title: "資料", area: area, measurement: .focusBlocks, plannedAmount: 2)
        let calculator = FlowProgressCalculator()

        calculator.applyFocusDuration(seconds: 12 * 60, area: area, todo: todo)
        calculator.applyFocusDuration(seconds: 13 * 60, area: area, todo: todo)

        #expect(todo.recordedFocusSeconds == 25 * 60)
        #expect(todo.actualProgress == 1)
        #expect(area.recordedFocusSeconds == 25 * 60)
    }

    @Test func twoHalfBlocksCompleteOneBlockTodo() {
        let area = Area(name: "読書", type: .habit)
        let todo = Todo(title: "タスク", area: area, measurement: .focusBlocks, plannedAmount: 2)
        let calculator = FlowProgressCalculator()

        calculator.applyFocusDuration(seconds: 12 * 60, area: area, todo: todo)
        calculator.applyFocusDuration(seconds: 12 * 60, area: area, todo: todo)

        #expect(todo.recordedFocusSeconds == 24 * 60)
        #expect(todo.actualProgress == 1)
        #expect(todo.status == .active)
        let expectedProgress = "\(String(localized: "1 Block")) / \(String(localized: "\(2) Blocks"))"
        #expect(TodoProgressCalculator().summary(
            measurement: todo.measurement,
            plannedAmount: todo.plannedAmount,
            actualProgress: todo.actualProgress,
            focusDurationSeconds: todo.focusDurationSeconds
        ) == expectedProgress)
    }

    @Test func manualBlockTodoProgressUsesTodoMeasurementWithoutAreaGoal() {
        let area = Area(name: "仕事", type: .neutral)
        let todo = Todo(title: "実装", area: area, measurement: .focusBlocks, plannedAmount: 2)
        let calculator = FlowProgressCalculator()

        calculator.applyFocusDuration(seconds: 25 * 60, area: area, todo: todo)

        #expect(area.recordedFocusSeconds == 25 * 60)
        #expect(todo.recordedFocusSeconds == 25 * 60)
        #expect(todo.actualProgress == 1)
        #expect(todo.status == .active)
    }

    @Test func occurrenceAreaDoesNotWriteFlowProgressToTodo() {
        let area = Area(
            name: "筋トレ",
            type: .habit,
            goalTarget: 1,
            goalPeriod: .daily,
            goalUnit: .occurrences,
            goalSchedule: .everyDay
        )
        let todo = Todo(title: "筋トレ", area: area, measurement: .checkbox)
        let calculator = FlowProgressCalculator()

        calculator.applyFocusDuration(seconds: 25 * 60, area: area, todo: todo)

        #expect(area.recordedFocusSeconds == 25 * 60)
        #expect(todo.recordedFocusSeconds == 0)
        #expect(todo.actualProgress == 0)
    }

    @Test func minuteAreaWritesFocusedMinutesToTodo() {
        let area = Area(
            name: "日本語",
            type: .habit,
            goalTarget: 30,
            goalPeriod: .daily,
            goalUnit: .minutes,
            goalSchedule: .everyDay
        )
        let todo = Todo(title: "日本語", area: area, measurement: .minutes, plannedAmount: 30)
        let calculator = FlowProgressCalculator()

        calculator.applyFocusDuration(seconds: 12 * 60, area: area, todo: todo)

        #expect(todo.recordedFocusSeconds == 12 * 60)
        #expect(todo.actualProgress == 12)
    }

    @Test func seekForwardAddsFiveMinutesWithoutChangingModeOrElapsedFocus() {
        let engine = FlowTimerEngine()
        let start = Date(timeIntervalSince1970: 4_000)
        let changedAt = start.addingTimeInterval(8 * 60)

        let sprint = engine.start(mode: .sprint, now: start)
        let extended = engine.seekForward(sprint, now: changedAt)

        #expect(extended.mode == .sprint)
        #expect(extended.plannedFocusDurationSeconds == 17 * 60)
        #expect(extended.plannedBreakDurationSeconds == 3 * 60)
        #expect(extended.plannedEndAt == sprint.plannedEndAt.addingTimeInterval(5 * 60))
        #expect(engine.actualFocusDuration(for: extended, now: changedAt) == 8 * 60)
        #expect(engine.remainingSeconds(for: extended, now: changedAt) == 9 * 60)
    }

    @Test func seekBackwardSubtractsFiveMinutesAndKeepsOneMinuteRemaining() {
        let engine = FlowTimerEngine()
        let start = Date(timeIntervalSince1970: 5_000)
        let changedAt = start.addingTimeInterval(20 * 60)

        let focus = engine.start(mode: .twentyFiveFive, now: start)
        let shortened = engine.seekBackward(focus, now: changedAt)
        let unchanged = engine.seekBackward(shortened, now: changedAt)

        #expect(shortened.mode == .twentyFiveFive)
        #expect(shortened.plannedFocusDurationSeconds == 21 * 60)
        #expect(shortened.plannedEndAt == start.addingTimeInterval(21 * 60))
        #expect(engine.remainingSeconds(for: shortened, now: changedAt) == 60)
        #expect(unchanged == shortened)
    }

    @Test func seekUsesPausedFocusTimeAndPreservesPauseState() {
        let engine = FlowTimerEngine()
        let start = Date(timeIntervalSince1970: 5_500)
        let pausedAt = start.addingTimeInterval(10 * 60)
        let focus = engine.start(mode: .twentyFiveFive, now: start)
        let paused = engine.pause(focus, now: pausedAt)

        let extended = engine.seekForward(paused, now: pausedAt.addingTimeInterval(30 * 60))
        let restored = engine.seekBackward(extended, now: pausedAt.addingTimeInterval(30 * 60))

        #expect(extended.phase == .paused)
        #expect(extended.pausedAt == pausedAt)
        #expect(extended.plannedFocusDurationSeconds == 30 * 60)
        #expect(engine.remainingSeconds(for: extended, now: pausedAt.addingTimeInterval(30 * 60)) == 20 * 60)
        #expect(restored.plannedFocusDurationSeconds == 25 * 60)
        #expect(engine.remainingSeconds(for: restored, now: pausedAt.addingTimeInterval(30 * 60)) == 15 * 60)
    }

    @Test func seekCrossesPresetThresholdsWithoutRenamingTheMode() {
        let engine = FlowTimerEngine()
        let start = Date(timeIntervalSince1970: 5_800)
        let sprint = engine.start(mode: .sprint, now: start)

        let seventeen = engine.seekForward(sprint, now: start)
        let twentyTwo = engine.seekForward(seventeen, now: start)
        let twentySeven = engine.seekForward(twentyTwo, now: start)

        #expect(twentySeven.mode == .sprint)
        #expect(twentySeven.plannedFocusDurationSeconds == 27 * 60)
        #expect(twentySeven.plannedBreakDurationSeconds == 5 * 60)
    }

    @Test func seekAdjustsRunningBreakAndKeepsOneMinuteRemaining() {
        let engine = FlowTimerEngine()
        let start = Date(timeIntervalSince1970: 6_000)
        let breakStartedAt = start.addingTimeInterval(26 * 60)
        let changedAt = breakStartedAt.addingTimeInterval(2 * 60)

        let initial = engine.start(mode: .twentyFiveFive, now: start)
        let inBreak = engine.startBreak(initial, now: breakStartedAt)
        let extended = engine.seekForward(inBreak, now: changedAt)
        let restored = engine.seekBackward(extended, now: changedAt)
        let shortenedToOneMinute = engine.seekBackward(restored, now: changedAt)
        let unchanged = engine.seekBackward(shortenedToOneMinute, now: changedAt)

        #expect(extended.phase == .breakTime)
        #expect(extended.plannedBreakDurationSeconds == 10 * 60)
        #expect(extended.plannedEndAt == inBreak.plannedEndAt.addingTimeInterval(5 * 60))
        #expect(engine.remainingSeconds(for: extended, now: changedAt) == 8 * 60)
        #expect(restored.plannedBreakDurationSeconds == 5 * 60)
        #expect(engine.remainingSeconds(for: restored, now: changedAt) == 3 * 60)
        #expect(shortenedToOneMinute.plannedBreakDurationSeconds == 3 * 60)
        #expect(engine.remainingSeconds(for: shortenedToOneMinute, now: changedAt) == 60)
        #expect(unchanged == shortenedToOneMinute)
    }

    @Test func seekUsesPausedBreakTimeAndPreservesLongBreakIdentity() {
        let engine = FlowTimerEngine()
        let start = Date(timeIntervalSince1970: 6_200)
        let breakStartedAt = start.addingTimeInterval(25 * 60)
        let pausedAt = breakStartedAt.addingTimeInterval(5 * 60)

        let focus = engine.start(mode: .twentyFiveFive, now: start)
        let longBreak = engine.startBreak(
            focus,
            now: breakStartedAt,
            plannedBreakDurationSeconds: FlowSeriesPolicy.longBreakDurationSeconds
        )
        let paused = engine.pause(longBreak, now: pausedAt)
        let shortened = engine.seekBackward(
            paused,
            now: pausedAt.addingTimeInterval(30 * 60)
        )

        #expect(shortened.phase == .paused)
        #expect(shortened.pausedAt == pausedAt)
        #expect(shortened.plannedBreakDurationSeconds == 15 * 60)
        #expect(engine.remainingSeconds(for: shortened, now: pausedAt.addingTimeInterval(30 * 60)) == 10 * 60)
        #expect(shortened.isLongBreak)
    }

    @Test func timelineEndTracksSeekAndModeChangesButStaysFixedWhilePaused() {
        let engine = FlowTimerEngine()
        let start = Date(timeIntervalSince1970: 6_300)
        let changedAt = start.addingTimeInterval(5 * 60)
        let initial = engine.start(mode: .twentyFiveFive, now: start)
        let extended = engine.seekForward(initial, now: changedAt)
        let deep = engine.changeMode(.fiftyTen, for: extended)
        let paused = engine.pause(deep, now: changedAt)

        #expect(engine.timelineEndAt(for: initial, now: changedAt) == start.addingTimeInterval(25 * 60))
        #expect(engine.timelineEndAt(for: extended, now: changedAt) == start.addingTimeInterval(30 * 60))
        #expect(engine.timelineEndAt(for: deep, now: changedAt) == start.addingTimeInterval(50 * 60))
        #expect(
            engine.timelineEndAt(
                for: paused,
                now: changedAt.addingTimeInterval(2 * 60 * 60)
            ) == start.addingTimeInterval(50 * 60)
        )
    }

    @Test func seekIsIgnoredOutsideActiveOrPausedTimerPhases() {
        let engine = FlowTimerEngine()
        let start = Date(timeIntervalSince1970: 6_400)
        let initial = engine.start(mode: .twentyFiveFive, now: start)
        let completed = engine.skipBreak(initial, now: start)

        #expect(engine.seekForward(completed, now: start) == completed)
        #expect(engine.seekBackward(completed, now: start) == completed)
    }

    @Test func changingModeMovesThePlannedEndWithoutResettingElapsedFocus() {
        let engine = FlowTimerEngine()
        let start = Date(timeIntervalSince1970: 6_500)
        let changedAt = start.addingTimeInterval(10 * 60)
        let initial = engine.start(mode: .twentyFiveFive, now: start)

        let deep = engine.changeMode(.fiftyTen, for: initial)

        #expect(deep.mode == .fiftyTen)
        #expect(deep.startedAt == start)
        #expect(deep.plannedFocusDurationSeconds == 50 * 60)
        #expect(deep.plannedBreakDurationSeconds == 10 * 60)
        #expect(engine.actualFocusDuration(for: deep, now: changedAt) == 10 * 60)
        #expect(engine.remainingSeconds(for: deep, now: changedAt) == 40 * 60)
    }

    @Test func restNeverProjectsAPlannedTimelineEnd() {
        let engine = FlowTimerEngine()
        let start = Date(timeIntervalSince1970: 6_600)
        let focus = engine.start(mode: .twentyFiveFive, now: start)
        let resting = engine.startBreak(focus, now: start.addingTimeInterval(25 * 60))
        let now = start.addingTimeInterval(26 * 60)
        let extended = engine.seekForward(resting, now: now)
        let paused = engine.pause(extended, now: now)
        let resumed = engine.resume(paused, now: now.addingTimeInterval(60))

        for state in [resting, extended, paused, resumed] {
            #expect(engine.timelineEndAt(for: state, now: now) == nil)
            #expect(engine.timelineEndAt(for: state, now: now.addingTimeInterval(3_600)) == nil)
        }
        #expect(engine.remainingSeconds(for: resting, now: now) == 4 * 60)
        #expect(engine.remainingSeconds(for: extended, now: now) == 9 * 60)
    }

    @Test func changingModeIsIgnoredDuringBreakIncludingPausedBreak() {
        let engine = FlowTimerEngine()
        let start = Date(timeIntervalSince1970: 6_600)
        let focus = engine.start(mode: .twentyFiveFive, now: start)
        let resting = engine.startBreak(focus, now: start.addingTimeInterval(25 * 60))
        let pausedRest = engine.pause(resting, now: start.addingTimeInterval(26 * 60))

        #expect(engine.changeMode(.fiftyTen, for: resting) == resting)
        #expect(engine.changeMode(.fiftyTen, for: pausedRest) == pausedRest)
    }

    @Test func changingModeAfterItsTargetKeepsElapsedFocusAsOvertime() {
        let engine = FlowTimerEngine()
        let start = Date(timeIntervalSince1970: 6_650)
        let changedAt = start.addingTimeInterval(27 * 60)
        let initial = engine.start(mode: .fiftyTen, now: start)

        let focus = engine.changeMode(.twentyFiveFive, for: initial)
        let deep = engine.changeMode(.fiftyTen, for: focus)

        #expect(focus.mode == .twentyFiveFive)
        #expect(engine.remainingSeconds(for: focus, now: changedAt) == -2 * 60)
        #expect(deep.mode == .fiftyTen)
        #expect(engine.remainingSeconds(for: deep, now: changedAt) == 23 * 60)
        #expect(engine.actualFocusDuration(for: deep, now: changedAt) == 27 * 60)
    }

    @Test @MainActor func breakProgressDrainsAndOvertimeUsesPlusPrefix() {
        let engine = FlowTimerEngine()
        let start = Date(timeIntervalSince1970: 6_700)
        let focus = engine.start(mode: .twentyFiveFive, now: start)
        let breakStartedAt = start.addingTimeInterval(25 * 60)
        let resting = engine.startBreak(focus, now: breakStartedAt)
        let defaults = UserDefaults(suiteName: "FlowTests.\(UUID().uuidString)")!
        let store = ActiveFlowStore(defaults: defaults, notifications: TestFlowNotificationService())
        store.timerState = resting

        #expect(store.phaseProgress(now: breakStartedAt) == 1)
        #expect(store.phaseProgress(now: breakStartedAt.addingTimeInterval(150)) == 0.5)
        #expect(store.phaseProgress(now: breakStartedAt.addingTimeInterval(5 * 60 + 1)) == 0)
        #expect(ActiveFlowStore.timeText(seconds: 3 * 60) == "03:00")
        #expect(store.remainingText(now: breakStartedAt.addingTimeInterval(5 * 60 + 1)) == "+00:01")
    }

    @Test func segmentedFlowCreditsEachTaskOnlyForItsOwnFocusTime() {
        let start = Date(timeIntervalSince1970: 7_000)
        let writing = Area(name: "執筆", type: .neutral)
        let review = Area(name: "レビュー", type: .neutral)
        let writingTodo = Todo(title: "本文", area: writing, measurement: .minutes, plannedAmount: 30)
        let reviewTodo = Todo(title: "確認", area: review, measurement: .minutes, plannedAmount: 20)
        let session = FlowSession(
            area: review,
            todo: reviewTodo,
            mode: .twentyFiveFive,
            startedAt: start,
            plannedEndAt: start.addingTimeInterval(25 * 60),
            endedAt: start.addingTimeInterval(25 * 60),
            plannedFocusDurationSeconds: 25 * 60,
            actualFocusDurationSeconds: 25 * 60,
            plannedBreakDurationSeconds: 5 * 60
        )
        let first = FlowSegment(
            session: session,
            area: writing,
            todo: writingTodo,
            startedAt: start,
            startFocusSeconds: 0
        )
        first.close(at: start.addingTimeInterval(16 * 60), totalFocusSeconds: 16 * 60)
        let second = FlowSegment(
            session: session,
            area: review,
            todo: reviewTodo,
            startedAt: start.addingTimeInterval(16 * 60),
            startFocusSeconds: 16 * 60
        )
        second.close(at: start.addingTimeInterval(25 * 60), totalFocusSeconds: 25 * 60)
        session.resolvedSegments = [first, second]

        FlowProgressCalculator().applySession(session, fallbackSeconds: 25 * 60)

        #expect(writingTodo.recordedFocusSeconds == 16 * 60)
        #expect(writingTodo.actualProgress == 16)
        #expect(reviewTodo.recordedFocusSeconds == 9 * 60)
        #expect(reviewTodo.actualProgress == 9)
        #expect(writing.recordedFocusSeconds == 16 * 60)
        #expect(review.recordedFocusSeconds == 9 * 60)
    }

    @Test(arguments: [false, true]) @MainActor
    func editingClosedSegmentAreaPreservesRunningOrPausedTimer(paused: Bool) throws {
        let schema = Schema([Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext
        let start = Date(timeIntervalSince1970: 8_000)
        let original = Area(name: "Original", type: .neutral)
        let current = Area(name: "Current", type: .neutral)
        let corrected = Area(name: "Corrected", type: .neutral)
        [original, current, corrected].forEach { context.insert($0) }
        let store = ActiveFlowStore(
            defaults: UserDefaults(suiteName: "FlowTests.\(UUID().uuidString)")!,
            notifications: TestFlowNotificationService()
        )
        store.configure(area: original, todo: nil, mode: .twentyFiveFive)
        store.start(area: original, todo: nil, modelContext: context, now: start)
        store.selectContext(area: current, todo: nil, modelContext: context, now: start.addingTimeInterval(300))
        let now = start.addingTimeInterval(420)
        if paused { store.pause(modelContext: context, now: now) }
        let session = try #require(store.activeSession)
        let segment = try #require(session.resolvedSegments.first { $0.endedAt != nil })
        let before = try #require(session.reconstructableTimerState)
        let remaining = FlowTimerEngine().remainingSeconds(for: before, now: now)
        try FlowHistoryEditor().update(
            segment: segment, in: session, todo: nil, area: corrected,
            focusSeconds: segment.resolvedFocusSeconds, memo: nil,
            modelContext: context, now: now
        )
        try context.save()
        store.synchronizeFromPersistence(modelContext: context, now: now)
        let after = try #require(store.timerState)
        #expect(segment.area?.id == corrected.id)
        #expect(session.area?.id == current.id)
        #expect(session.reconstructableTimerState == before)
        #expect(after == before)
        #expect(FlowTimerEngine().remainingSeconds(for: after, now: now) == remaining)
        #expect(remaining == 18 * 60)
        #expect(session.resolvedSegments.contains { $0.endedAt == nil })
    }

    @Test @MainActor func timerRingRetainsAreasAcrossSwitchPauseRestoreAndExtension() throws {
        let schema = Schema([Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext
        let start = Date(timeIntervalSince1970: 8_000)
        let blue = Area(name: "Blue", type: .neutral, colorHex: "#007AFF")
        let green = Area(name: "Green", type: .neutral, colorHex: "#34C759")
        let orange = Area(name: "Orange", type: .neutral, colorHex: "#FF9500")
        [blue, green, orange].forEach { context.insert($0) }
        let store = ActiveFlowStore(
            defaults: UserDefaults(suiteName: "FlowTests.\(UUID().uuidString)")!,
            notifications: TestFlowNotificationService()
        )
        store.configure(area: blue, todo: nil, mode: .twentyFiveFive)
        store.start(area: blue, todo: nil, modelContext: context, now: start)
        #expect(store.timerRingSlices(now: start).isEmpty)
        store.selectContext(area: green, todo: nil, modelContext: context, now: start.addingTimeInterval(720))
        #expect(store.timerRingSlices(now: start.addingTimeInterval(720)) == [
            FlowTimerRingSlice(start: 0, end: 0.48, colorHex: blue.colorHex)
        ])
        let expected = [
            FlowTimerRingSlice(start: 0, end: 0.48, colorHex: blue.colorHex),
            FlowTimerRingSlice(start: 0.48, end: 0.6, colorHex: green.colorHex)
        ]
        store.pause(modelContext: context, now: start.addingTimeInterval(900))
        #expect(store.timerRingSlices(now: start.addingTimeInterval(1_200)) == expected)

        let restored = ActiveFlowStore(
            defaults: UserDefaults(suiteName: "FlowTests.\(UUID().uuidString)")!,
            notifications: TestFlowNotificationService()
        )
        restored.synchronizeFromPersistence(modelContext: context, now: start.addingTimeInterval(1_200))
        #expect(restored.timerRingSlices(now: start.addingTimeInterval(1_200)) == expected)
        store.selectContext(area: orange, todo: nil, modelContext: context, now: start.addingTimeInterval(1_200))
        store.resume(modelContext: context, now: start.addingTimeInterval(1_500))
        let now = start.addingTimeInterval(1_800)
        #expect(store.timerRingSlices(now: now) == expected + [
            FlowTimerRingSlice(start: 0.6, end: 0.8, colorHex: orange.colorHex)
        ])
        store.seekForward(modelContext: context, now: now)
        #expect(store.timerRingSlices(now: now) == [
            FlowTimerRingSlice(start: 0, end: 0.4, colorHex: blue.colorHex),
            FlowTimerRingSlice(start: 0.4, end: 0.5, colorHex: green.colorHex),
            FlowTimerRingSlice(start: 0.5, end: 2.0 / 3, colorHex: orange.colorHex)
        ])
        #expect(store.timerRingSlices(now: start.addingTimeInterval(5_000)).last?.end == 4_400.0 / 1_800)
        let state = try #require(store.timerState)
        store.timerState = FlowTimerEngine().startBreak(state, now: now)
        #expect(store.timerRingSlices(now: now).isEmpty)
        store.timerState = FlowTimerEngine().pause(try #require(store.timerState), now: now)
        #expect(store.timerRingSlices(now: now.addingTimeInterval(60)).isEmpty)
    }

    @Test func timerRingRetainsOvertimeCoordinatesAndIgnoresZeroLengthSegments() {
        let start = Date(timeIntervalSince1970: 8_000)
        let area = Area(name: "Area", type: .neutral)
        let session = FlowSession(
            area: area, mode: .twentyFiveFive, startedAt: start,
            plannedEndAt: start.addingTimeInterval(1_500),
            plannedFocusDurationSeconds: 1_500, plannedBreakDurationSeconds: 300
        )
        let projection = FlowTimerRingProjection()
        #expect(projection.slices(session: session, plannedSeconds: 1_500, focusedSeconds: 100).isEmpty)
        let first = FlowSegment(session: session, area: area, todo: nil, startedAt: start, startFocusSeconds: 0)
        first.close(at: start.addingTimeInterval(1_600), totalFocusSeconds: 1_600)
        let overtime = FlowSegment(session: session, area: area, todo: nil, startedAt: start, startFocusSeconds: 1_600)
        session.resolvedSegments = [overtime, first]
        #expect(projection.slices(session: session, plannedSeconds: 1_500, focusedSeconds: 1_700) == [
            FlowTimerRingSlice(start: 0, end: 1_600.0 / 1_500, colorHex: area.colorHex),
            FlowTimerRingSlice(start: 1_600.0 / 1_500, end: 1_700.0 / 1_500, colorHex: area.colorHex)
        ])
        #expect(projection.slices(session: session, plannedSeconds: 0, focusedSeconds: 100).isEmpty)
        #expect(projection.slices(session: session, plannedSeconds: 1_500, focusedSeconds: -1).isEmpty)
    }

    @Test @MainActor func activeFlowSwitchesTaskWithoutResettingTimer() throws {
        let schema = Schema([Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext
        let start = Date(timeIntervalSince1970: 8_000)
        let firstArea = Area(name: "執筆", type: .neutral)
        let secondArea = Area(name: "確認", type: .neutral)
        let firstTodo = Todo(title: "本文", area: firstArea, measurement: .minutes, plannedAmount: 30)
        let secondTodo = Todo(title: "レビュー", area: secondArea, measurement: .minutes, plannedAmount: 20)
        context.insert(firstArea)
        context.insert(secondArea)
        context.insert(firstTodo)
        context.insert(secondTodo)

        let defaults = UserDefaults(suiteName: "FlowTests.\(UUID().uuidString)")!
        let store = ActiveFlowStore(defaults: defaults, notifications: TestFlowNotificationService())
        store.configure(area: firstArea, todo: firstTodo, mode: .twentyFiveFive)
        store.start(area: firstArea, todo: firstTodo, modelContext: context, now: start)
        store.selectContext(
            area: secondArea,
            todo: secondTodo,
            modelContext: context,
            now: start.addingTimeInterval(16 * 60)
        )

        #expect(store.timerState?.startedAt == start)
        #expect(store.selectedTodoID == secondTodo.id)
        #expect(store.activeSession?.resolvedSegments.count == 2)

        store.stop(modelContext: context, now: start.addingTimeInterval(25 * 60))

        let segments = store.activeSession?.resolvedSegments.sorted { $0.startedAt < $1.startedAt } ?? []
        #expect(segments.map(\.resolvedFocusSeconds) == [16 * 60, 9 * 60])
        #expect(firstTodo.recordedFocusSeconds == 16 * 60)
        #expect(secondTodo.recordedFocusSeconds == 9 * 60)
    }

    @Test @MainActor func subMinuteTaskSwitchTransfersElapsedTimeToNewTask() throws {
        let schema = Schema([Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext
        let start = Date(timeIntervalSince1970: 8_250)
        let firstArea = Area(name: "AWS", type: .neutral)
        let secondArea = Area(name: "読書", type: .neutral)
        let firstTodo = Todo(title: "AWS", area: firstArea, measurement: .minutes, plannedAmount: 30)
        let secondTodo = Todo(title: "本を読む", area: secondArea, measurement: .minutes, plannedAmount: 20)
        context.insert(firstArea)
        context.insert(secondArea)
        context.insert(firstTodo)
        context.insert(secondTodo)

        let defaults = UserDefaults(suiteName: "FlowTests.\(UUID().uuidString)")!
        let store = ActiveFlowStore(defaults: defaults, notifications: TestFlowNotificationService())
        store.configure(area: firstArea, todo: firstTodo, mode: .twentyFiveFive)
        store.start(area: firstArea, todo: firstTodo, modelContext: context, now: start)
        let sessionID = try #require(store.activeSession?.id)

        store.selectContext(
            area: secondArea,
            todo: secondTodo,
            modelContext: context,
            now: start.addingTimeInterval(30)
        )

        let activeSegment = try #require(store.activeSession?.resolvedSegments.first)
        #expect(store.activeSession?.id == sessionID)
        #expect(store.activeSession?.resolvedSegments.count == 1)
        #expect(activeSegment.startedAt == start)
        #expect(activeSegment.startFocusSeconds == 0)
        #expect(activeSegment.todo?.id == secondTodo.id)
        #expect(activeSegment.area?.id == secondArea.id)

        store.stop(modelContext: context, now: start.addingTimeInterval(2 * 60))

        #expect(firstTodo.recordedFocusSeconds == 0)
        #expect(secondTodo.recordedFocusSeconds == 2 * 60)
    }

    @Test(arguments: [(59, false, 0), (60, false, 0), (59, true, 0), (60, true, 0),
                      (59, false, 120), (60, false, 120), (59, true, 120), (60, true, 120)])
    func pickerMemoUsesCurrentSegmentFocusedTime(
        seconds: Int, paused: Bool, priorSeconds: Int
    ) throws {
        let schema = Schema([Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let container = try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        ])
        let context = container.mainContext
        let area = Area(name: "Work", type: .neutral)
        let first = Todo(title: "First", area: area)
        let current = Todo(title: "Current", area: area)
        let next = Todo(title: "Next", area: area)
        context.insert(area)
        for todo in [first, current, next] { context.insert(todo) }
        let store = ActiveFlowStore(
            defaults: UserDefaults(suiteName: "FlowTests.\(UUID())")!,
            notifications: TestFlowNotificationService()
        )
        let start = Date(timeIntervalSince1970: 400_000)
        store.configure(area: area, todo: priorSeconds == 0 ? current : first)
        store.start(area: area, todo: priorSeconds == 0 ? current : first,
                    modelContext: context, now: start)
        let session = try #require(store.activeSession)
        let deadline = store.timerState?.plannedEndAt
        if priorSeconds > 0 {
            #expect(store.selectPickerContext(area: area, todo: current, modelContext: context,
                                             now: start.addingTimeInterval(Double(priorSeconds))))
            #expect(store.completeTaskSwitchMemo(nil, modelContext: context,
                                                now: start.addingTimeInterval(Double(priorSeconds))))
        }
        let boundary = start.addingTimeInterval(Double(priorSeconds + seconds))
        if paused { store.pause(modelContext: context, now: boundary) }
        let switchDate = paused ? boundary.addingTimeInterval(300) : boundary
        #expect(store.selectPickerContext(area: area, todo: next, modelContext: context, now: switchDate))
        #expect(store.activeSession?.id == session.id)
        #expect(store.timerState?.plannedEndAt == deadline)
        #expect(store.phase == (paused ? .paused : .focusing))
        if seconds < 60 {
            #expect(store.pendingTaskSwitch == nil)
            #expect(store.selectedTodoID == next.id)
            let segment = try #require(session.resolvedSegments.last(where: { $0.endedAt == nil }))
            #expect(segment.todo?.id == next.id)
            #expect(segment.startFocusSeconds == priorSeconds)
            #expect(segment.startedAt == start.addingTimeInterval(Double(priorSeconds)))
            #expect(!session.resolvedSegments.contains { $0.todo?.id == current.id })
        } else {
            #expect(store.pendingTaskSwitch?.todo.id == current.id)
            #expect(store.selectedTodoID == current.id)
        }
    }

    @Test func subMinuteAreaSelectionCreatesTaskWithoutMemo() throws {
        let schema = Schema([Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let container = try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        ])
        let context = container.mainContext
        let area = Area(name: "Work", type: .neutral)
        let destination = Area(name: "Study", type: .neutral)
        let old = Todo(title: "Old", area: area)
        context.insert(area)
        context.insert(destination)
        context.insert(old)
        let store = ActiveFlowStore(
            defaults: UserDefaults(suiteName: "FlowTests.\(UUID())")!,
            notifications: TestFlowNotificationService()
        )
        let start = Date(timeIntervalSince1970: 400_000)
        store.start(area: area, todo: old, modelContext: context, now: start)
        #expect(store.selectPickerContext(area: destination, todo: nil, modelContext: context,
                                         now: start.addingTimeInterval(59)))
        #expect(store.pendingTaskSwitch == nil)
        let task = try #require(store.activeSession?.todo)
        #expect(task.id != old.id)
        #expect(task.title.isEmpty)
        #expect(task.area?.id == destination.id)
        #expect(store.activeSession?.resolvedSegments.count == 1)
        #expect(store.activeSession?.resolvedSegments.first?.todo?.id == task.id)
    }

    @Test func contextSwitchTransfersOnlyWhenSegmentIsStrictlyUnderOneMinute() {
        let policy = FlowContextSwitchPolicy()

        #expect(policy.shouldTransferCurrentSegment(totalFocusSeconds: 59, segmentStartFocusSeconds: 0))
        #expect(!policy.shouldTransferCurrentSegment(totalFocusSeconds: 60, segmentStartFocusSeconds: 0))
    }

    @Test @MainActor func returningWithinOneMinuteMergesBackIntoPreviousTaskSegment() throws {
        let schema = Schema([Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext
        let start = Date(timeIntervalSince1970: 8_400)
        let firstArea = Area(name: "AWS", type: .neutral)
        let secondArea = Area(name: "読書", type: .neutral)
        let firstTodo = Todo(title: "AWS", area: firstArea, measurement: .minutes, plannedAmount: 30)
        let secondTodo = Todo(title: "本を読む", area: secondArea, measurement: .minutes, plannedAmount: 20)
        context.insert(firstArea)
        context.insert(secondArea)
        context.insert(firstTodo)
        context.insert(secondTodo)

        let defaults = UserDefaults(suiteName: "FlowTests.\(UUID().uuidString)")!
        let store = ActiveFlowStore(defaults: defaults, notifications: TestFlowNotificationService())
        store.configure(area: firstArea, todo: firstTodo, mode: .twentyFiveFive)
        store.start(area: firstArea, todo: firstTodo, modelContext: context, now: start)
        let sessionID = try #require(store.activeSession?.id)

        store.selectContext(
            area: secondArea,
            todo: secondTodo,
            modelContext: context,
            now: start.addingTimeInterval(2 * 60)
        )
        store.selectContext(
            area: firstArea,
            todo: firstTodo,
            modelContext: context,
            now: start.addingTimeInterval(2 * 60 + 30)
        )

        let activeSegment = try #require(store.activeSession?.resolvedSegments.first)
        #expect(store.activeSession?.id == sessionID)
        #expect(store.activeSession?.resolvedSegments.count == 1)
        #expect(activeSegment.todo?.id == firstTodo.id)
        #expect(activeSegment.startedAt == start)
        #expect(activeSegment.endedAt == nil)

        store.stop(modelContext: context, now: start.addingTimeInterval(3 * 60))

        #expect(firstTodo.recordedFocusSeconds == 3 * 60)
        #expect(secondTodo.recordedFocusSeconds == 0)
    }

    @Test @MainActor func cancellingResultMemoRestoresFlowAndRemovesProvisionalProgress() throws {
        let schema = Schema([Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext
        let start = Date(timeIntervalSince1970: 8_500)
        let area = Area(name: "執筆", type: .neutral)
        let todo = Todo(title: "本文", area: area, measurement: .minutes, plannedAmount: 30)
        context.insert(area)
        context.insert(todo)

        let defaults = UserDefaults(suiteName: "FlowTests.\(UUID().uuidString)")!
        let store = ActiveFlowStore(defaults: defaults, notifications: TestFlowNotificationService())
        store.configure(area: area, todo: todo, mode: .twentyFiveFive)
        store.start(area: area, todo: todo, modelContext: context, now: start)
        store.stop(modelContext: context, now: start.addingTimeInterval(10 * 60))

        #expect(store.phase == .awaitingResult)
        #expect(todo.recordedFocusSeconds == 10 * 60)
        #expect(store.activeSession?.resolvedSegments.first?.endedAt != nil)

        store.cancelResultMemo(modelContext: context, now: start.addingTimeInterval(10 * 60 + 10))

        #expect(store.phase == .focusing)
        #expect(store.activeSession?.status == .active)
        #expect(store.activeSession?.resolvedSegments.first?.endedAt == nil)
        #expect(todo.recordedFocusSeconds == 0)
        #expect(area.recordedFocusSeconds == 0)
    }

    @Test @MainActor func completingWithoutMemoPreservesExistingTaskMemo() throws {
        let schema = Schema([Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext
        let start = Date(timeIntervalSince1970: 8_750)
        let area = Area(name: "執筆", type: .neutral)
        let todo = Todo(
            title: "本文",
            notes: "既存のメモ",
            area: area,
            measurement: .minutes,
            plannedAmount: 30
        )
        context.insert(area)
        context.insert(todo)

        let defaults = UserDefaults(suiteName: "FlowTests.\(UUID().uuidString)")!
        let store = ActiveFlowStore(defaults: defaults, notifications: TestFlowNotificationService())
        store.configure(area: area, todo: todo, mode: .twentyFiveFive)
        store.start(area: area, todo: todo, modelContext: context, now: start)
        store.stop(modelContext: context, now: start.addingTimeInterval(10 * 60))
        let session = try #require(store.activeSession)

        store.completeResult(nil, modelContext: context, now: start.addingTimeInterval(10 * 60 + 1))

        #expect(todo.notes == "既存のメモ")
        #expect(session.result == nil)
        #expect(session.status == .completed)
    }

    @Test @MainActor func startingBreakWithoutMemoPreservesExistingTaskMemo() throws {
        let schema = Schema([Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext
        let start = Date(timeIntervalSince1970: 8_900)
        let area = Area(name: "執筆", type: .neutral)
        let todo = Todo(
            title: "本文",
            notes: "既存のメモ",
            area: area,
            measurement: .minutes,
            plannedAmount: 30
        )
        context.insert(area)
        context.insert(todo)

        let defaults = UserDefaults(suiteName: "FlowTests.\(UUID().uuidString)")!
        let store = ActiveFlowStore(defaults: defaults, notifications: TestFlowNotificationService())
        store.configure(area: area, todo: todo, mode: .twentyFiveFive)
        store.start(area: area, todo: todo, modelContext: context, now: start)
        store.requestBreakMemo(modelContext: context, now: start.addingTimeInterval(25 * 60))
        let session = try #require(store.activeSession)

        store.completeBreakMemo(nil, modelContext: context, now: start.addingTimeInterval(25 * 60 + 1))

        #expect(todo.notes == "既存のメモ")
        #expect(session.result == nil)
        #expect(store.phase == .breakTime)
    }

    @Test @MainActor func everyEligibleRestPressPublishesANewVisualInteraction() throws {
        let schema = Schema([Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext
        let start = Date(timeIntervalSince1970: 8_950)
        let area = Area(name: "執筆", type: .neutral)
        context.insert(area)

        let defaults = UserDefaults(suiteName: "FlowTests.\(UUID().uuidString)")!
        let store = ActiveFlowStore(defaults: defaults, notifications: TestFlowNotificationService())

        store.requestBreakMemo(modelContext: context, now: start)
        #expect(store.flowBreakInteraction == nil)
        #expect(!store.canRequestBreak)

        store.configure(area: area, todo: nil, mode: .twentyFiveFive)
        store.start(area: area, todo: nil, modelContext: context, now: start)
        #expect(store.canRequestBreak)

        let firstRequestAt = start.addingTimeInterval(5 * 60)
        store.requestBreakMemo(modelContext: context, now: firstRequestAt)
        let firstRequest = try #require(store.flowBreakInteraction)
        #expect(firstRequest.sequence == 1)
        #expect(firstRequest.kind == .requested)
        #expect(firstRequest.occurredAt == firstRequestAt)
        #expect(store.phase == .focusing)

        store.cancelBreakMemo()
        #expect(store.flowBreakInteraction == firstRequest)

        let secondRequestAt = firstRequestAt.addingTimeInterval(1)
        store.requestBreakMemo(modelContext: context, now: secondRequestAt)
        let secondRequest = try #require(store.flowBreakInteraction)
        #expect(secondRequest.sequence == 2)
        #expect(secondRequest.kind == .requested)
        #expect(secondRequest.occurredAt == secondRequestAt)

        let breakStartedAt = secondRequestAt.addingTimeInterval(1)
        store.completeBreakMemo(nil, modelContext: context, now: breakStartedAt)
        let breakStarted = try #require(store.flowBreakInteraction)
        #expect(breakStarted.sequence == 3)
        #expect(breakStarted.kind == .started(isLong: false))
        #expect(breakStarted.occurredAt == breakStartedAt)
        #expect(store.flowStreamBreakStyle == .regular)
        #expect(!store.canRequestBreak)

        store.requestBreakMemo(
            modelContext: context,
            now: breakStartedAt.addingTimeInterval(1)
        )
        #expect(store.flowBreakInteraction == breakStarted)
    }

    @Test @MainActor func startingWorkDuringBreakImmediatelyCreatesNextFlow() throws {
        let schema = Schema([Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext
        let start = Date(timeIntervalSince1970: 9_000)
        let breakStartedAt = start.addingTimeInterval(25 * 60)
        let restartedAt = breakStartedAt.addingTimeInterval(2 * 60)
        let area = Area(name: "仕事", type: .neutral)
        let todo = Todo(title: "実装", area: area)
        context.insert(area)
        context.insert(todo)

        let defaults = UserDefaults(suiteName: "FlowTests.\(UUID().uuidString)")!
        let store = ActiveFlowStore(defaults: defaults, notifications: TestFlowNotificationService())
        store.configure(area: area, todo: todo, mode: .twentyFiveFive)
        store.start(area: area, todo: todo, modelContext: context, now: start)
        let firstSession = try #require(store.activeSession)
        store.startBreak(modelContext: context, now: breakStartedAt)
        #expect(store.flowBreakInteraction?.kind == .started(isLong: false))

        store.startNextFlow(
            area: area,
            todo: todo,
            modelContext: context,
            now: restartedAt
        )

        #expect(firstSession.status == .completed)
        #expect(firstSession.endedAt == restartedAt)
        #expect(store.phase == .focusing)
        #expect(store.flowBreakInteraction == nil)
        #expect(store.timerState?.startedAt == restartedAt)
        #expect(store.activeSession?.id != firstSession.id)
        #expect(store.activeSession?.seriesID == firstSession.seriesID)

        let breaks = try context.fetch(FetchDescriptor<FlowBreak>())
        #expect(breaks.count == 1)
        #expect(breaks[0].previousSessionID == firstSession.id)
        #expect(breaks[0].nextSessionID == store.activeSession?.id)
        #expect(breaks[0].connectedUntil == restartedAt)
    }

    @Test @MainActor func destroyingDuringBreakDeletesOnlyBreak() throws {
        let schema = Schema([Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext
        let start = Date(timeIntervalSince1970: 10_000)
        let breakStartedAt = start.addingTimeInterval(25 * 60)
        let area = Area(name: "仕事", type: .neutral)
        let todo = Todo(title: "実装", area: area, measurement: .minutes, plannedAmount: 60)
        context.insert(area)
        context.insert(todo)

        let defaults = UserDefaults(suiteName: "FlowTests.\(UUID().uuidString)")!
        let store = ActiveFlowStore(defaults: defaults, notifications: TestFlowNotificationService())
        store.configure(area: area, todo: todo, mode: .twentyFiveFive)
        store.start(area: area, todo: todo, modelContext: context, now: start)
        let sessionID = try #require(store.activeSession?.id)
        store.startBreak(modelContext: context, now: breakStartedAt)
        #expect(store.flowBreakInteraction?.kind == .started(isLong: false))

        store.destroy(modelContext: context, now: breakStartedAt.addingTimeInterval(60))

        let sessions = try context.fetch(FetchDescriptor<FlowSession>())
        let flowBreak = try #require(context.fetch(FetchDescriptor<FlowBreak>()).first)
        #expect(sessions.map(\.id) == [sessionID])
        #expect(sessions.first?.status == .completed)
        #expect(flowBreak.deletedAt == breakStartedAt.addingTimeInterval(60))
        #expect(store.flowBreakInteraction == nil)
        #expect(todo.recordedFocusSeconds == 25 * 60)
        #expect(todo.actualProgress == 25)
        #expect(area.recordedFocusSeconds == 25 * 60)
        #expect(store.timerState == nil)
    }

    @Test @MainActor func destroyingCreditedFlowRollsBackTaskAndAreaProgress() throws {
        let schema = Schema([Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext
        let start = Date(timeIntervalSince1970: 11_000)
        let area = Area(name: "仕事", type: .neutral)
        let todo = Todo(title: "実装", area: area, measurement: .minutes, plannedAmount: 25)
        context.insert(area)
        context.insert(todo)

        let defaults = UserDefaults(suiteName: "FlowTests.\(UUID().uuidString)")!
        let store = ActiveFlowStore(defaults: defaults, notifications: TestFlowNotificationService())
        store.configure(area: area, todo: todo, mode: .twentyFiveFive)
        store.start(area: area, todo: todo, modelContext: context, now: start)
        store.stop(modelContext: context, now: start.addingTimeInterval(25 * 60))
        #expect(todo.isCompleted)

        store.destroy(modelContext: context, now: start.addingTimeInterval(25 * 60 + 1))

        #expect(try context.fetch(FetchDescriptor<FlowSession>()).isEmpty)
        #expect(todo.recordedFocusSeconds == 0)
        #expect(todo.actualProgress == 0)
        #expect(!todo.isCompleted)
        #expect(area.recordedFocusSeconds == 0)
        #expect(store.timerState == nil)
    }

    @Test @MainActor func startingAfterContinuationWindowCreatesNewSeries() throws {
        let schema = Schema([Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext
        let start = Date(timeIntervalSince1970: 12_000)
        let breakStartedAt = start.addingTimeInterval(25 * 60)
        let restartedAt = breakStartedAt.addingTimeInterval(7 * 60 + 31)
        let area = Area(name: "仕事", type: .neutral)
        context.insert(area)

        let defaults = UserDefaults(suiteName: "FlowTests.\(UUID().uuidString)")!
        let store = ActiveFlowStore(defaults: defaults, notifications: TestFlowNotificationService())
        store.configure(area: area, todo: nil, mode: .twentyFiveFive)
        store.start(area: area, todo: nil, modelContext: context, now: start)
        let firstSeriesID = try #require(store.activeSession?.seriesID)
        store.startBreak(modelContext: context, now: breakStartedAt)
        store.startNextFlow(area: area, todo: nil, modelContext: context, now: restartedAt)

        #expect(store.activeSession?.seriesID != firstSeriesID)
        let flowBreak = try #require(context.fetch(FetchDescriptor<FlowBreak>()).first)
        #expect(flowBreak.nextSessionID == nil)
    }

    @Test @MainActor func fourthAccumulatedBlockStartsLongBreak() throws {
        let schema = Schema([Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext
        let start = Date(timeIntervalSince1970: 20_000)
        let area = Area(name: "仕事", type: .neutral)
        context.insert(area)

        let defaults = UserDefaults(suiteName: "FlowTests.\(UUID().uuidString)")!
        let store = ActiveFlowStore(defaults: defaults, notifications: TestFlowNotificationService())
        store.configure(area: area, todo: nil, mode: .twentyFiveFive)
        store.start(area: area, todo: nil, modelContext: context, now: start)
        let seriesID = try #require(store.activeSession?.seriesID)
        let prior = FlowSession(
            seriesID: seriesID,
            area: area,
            mode: .twentyFiveFive,
            phase: .completed,
            status: .completed,
            startedAt: start.addingTimeInterval(-75 * 60),
            plannedEndAt: start,
            endedAt: start,
            plannedFocusDurationSeconds: 75 * 60,
            actualFocusDurationSeconds: 75 * 60,
            plannedBreakDurationSeconds: 5 * 60
        )
        context.insert(prior)

        store.startBreak(modelContext: context, now: start.addingTimeInterval(25 * 60))

        #expect(store.timerState?.plannedBreakDurationSeconds == 20 * 60)
        #expect(store.timerState?.isLongBreak == true)
        #expect(store.flowBreakInteraction?.kind == .started(isLong: true))
        #expect(store.flowStreamBreakStyle == .long)
        let flowBreak = try #require(context.fetch(FetchDescriptor<FlowBreak>()).first)
        #expect(flowBreak.isLongBreak)
        #expect(flowBreak.continuationDeadline == start.addingTimeInterval(25 * 60 + 30 * 60))

        let breakStartedAt = start.addingTimeInterval(25 * 60)
        store.seekBackward(modelContext: context, now: breakStartedAt)

        #expect(store.timerState?.plannedBreakDurationSeconds == 15 * 60)
        #expect(store.timerState?.plannedEndAt == breakStartedAt.addingTimeInterval(15 * 60))
        #expect(store.timerState?.isLongBreak == true)
        #expect(store.flowStreamBreakStyle == .long)
        #expect(flowBreak.plannedDurationSeconds == 20 * 60)
        #expect(flowBreak.continuationDeadline == breakStartedAt.addingTimeInterval(30 * 60))
    }

    @Test @MainActor func flowNotificationsWarnAfterOneActiveHourAndAccountForPause() throws {
        let schema = Schema([Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext
        let start = Date(timeIntervalSince1970: 25_000)
        let area = Area(name: "仕事", type: .neutral)
        let notifications = TestFlowNotificationService()
        context.insert(area)

        let defaults = UserDefaults(suiteName: "FlowTests.\(UUID().uuidString)")!
        let store = ActiveFlowStore(defaults: defaults, notifications: notifications)
        store.configure(area: area, todo: nil, mode: .twentyFiveFive)
        store.start(area: area, todo: nil, modelContext: context, now: start)

        #expect(notifications.focusFinishedDates.last == start.addingTimeInterval(25 * 60))
        #expect(notifications.runningTooLong.last?.phase == .focus)
        #expect(notifications.runningTooLong.last?.fireDate == start.addingTimeInterval(60 * 60))

        store.pause(modelContext: context, now: start.addingTimeInterval(10 * 60))
        store.resume(modelContext: context, now: start.addingTimeInterval(20 * 60))

        #expect(notifications.focusFinishedDates.last == start.addingTimeInterval(35 * 60))
        #expect(notifications.runningTooLong.last?.phase == .focus)
        #expect(notifications.runningTooLong.last?.fireDate == start.addingTimeInterval(70 * 60))
    }

    @Test @MainActor func adjustedFocusHasOneHourReminderUnlessItCoincidesWithCompletion() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self, configurations: config)
        let context = container.mainContext
        let start = Date(timeIntervalSince1970: 25_000)
        let area = Area(name: "Work", type: .neutral)
        context.insert(area)
        let notifications = TestFlowNotificationService()
        let store = ActiveFlowStore(defaults: UserDefaults(suiteName: "FlowTests.\(UUID().uuidString)")!, notifications: notifications)
        store.configure(area: area, todo: nil, mode: .twentyFiveFive)
        store.start(area: area, todo: nil, modelContext: context, now: start)
        for _ in 0..<6 { store.seekForward(modelContext: context, now: start) }
        let remindersAtOneHour = notifications.runningTooLong.count
        store.seekForward(modelContext: context, now: start)
        #expect(store.timerState?.plannedFocusDurationSeconds == 3_600)
        #expect(notifications.focusFinishedDates.last == start.addingTimeInterval(3_600))
        #expect(notifications.runningTooLong.count == remindersAtOneHour)
        let cancellations = notifications.cancelCount
        store.seekForward(modelContext: context, now: start)
        #expect(store.timerState?.plannedFocusDurationSeconds == 3_900)
        #expect(notifications.cancelCount > cancellations)
        #expect(notifications.runningTooLong.count == remindersAtOneHour + 1)
        #expect(notifications.runningTooLong.last?.fireDate == start.addingTimeInterval(3_600))
        #expect(notifications.focusFinishedDates.last == start.addingTimeInterval(3_900))
        store.pause(modelContext: context, now: start.addingTimeInterval(60))
        store.resume(modelContext: context, now: start.addingTimeInterval(120))
        #expect(notifications.runningTooLong.count == remindersAtOneHour + 2)
        #expect(notifications.runningTooLong.last?.fireDate == start.addingTimeInterval(3_660))
        store.seekBackward(modelContext: context, now: start.addingTimeInterval(120))
        #expect(notifications.focusFinishedDates.last == start.addingTimeInterval(3_660))
        #expect(notifications.runningTooLong.count == remindersAtOneHour + 2)
        store.seekForward(modelContext: context, now: start.addingTimeInterval(120))
        store.seekForward(modelContext: context, now: start.addingTimeInterval(3_661))
        #expect(notifications.runningTooLong.count == remindersAtOneHour + 3)
    }

    @Test func adjustedCompletionTitlesUsePlannedMinutes() {
        for minutes in [12, 20, 45, 50, 60, 65] {
            let title = LocalFlowNotificationService.focusTitle(focusedSeconds: minutes * 60)
            #expect(title.contains(String(minutes)))
        }
    }

    @Test func deniedLocalDeliveryRetainsRemoteScheduleUntilExplicitCancellation() throws {
        let suiteName = "FlowNotificationTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let center = TestFlowUserNotificationCenter()
        let service = LocalFlowNotificationService(center: center, defaults: defaults)
        service.scheduleFocusFinished(mode: .fiftyTen, focusedSeconds: 3_600, fireDate: .now.addingTimeInterval(3_600))
        let id = try #require(center.requestedIdentifiers.last)
        center.completeAdd(for: id, error: CocoaError(.userCancelled))
        #expect(center.removedPendingBatches.isEmpty)
        service.cancelPendingFlowNotifications()
        #expect(center.removedPendingBatches.contains { $0.contains(id) })
    }

    @Test func staleNotificationRegistrationCannotSurviveCancellation() throws {
        let suiteName = "FlowNotificationTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let center = TestFlowUserNotificationCenter()
        let service = LocalFlowNotificationService(center: center, defaults: defaults)

        service.scheduleRunningTooLong(
            phase: .focus,
            fireDate: Date.now.addingTimeInterval(60 * 60)
        )
        let staleIdentifier = try #require(center.requestedIdentifiers.last)

        service.cancelPendingFlowNotifications()
        service.scheduleRunningTooLong(
            phase: .focus,
            fireDate: Date.now.addingTimeInterval(60 * 60)
        )
        let currentIdentifier = try #require(center.requestedIdentifiers.last)

        #expect(staleIdentifier != currentIdentifier)
        center.completeAdd(for: staleIdentifier)
        #expect(!center.pendingIdentifiers.contains(staleIdentifier))
        #expect(center.pendingIdentifiers.contains(currentIdentifier))
        #expect(!center.removedPendingBatches.contains([currentIdentifier]))
    }

    @Test @MainActor func breakNotificationsWarnAfterOneActiveHourAndResumeAsBreak() throws {
        let schema = Schema([Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext
        let start = Date(timeIntervalSince1970: 28_000)
        let breakStart = start.addingTimeInterval(25 * 60)
        let area = Area(name: "仕事", type: .neutral)
        let notifications = TestFlowNotificationService()
        context.insert(area)

        let defaults = UserDefaults(suiteName: "FlowTests.\(UUID().uuidString)")!
        let store = ActiveFlowStore(defaults: defaults, notifications: notifications)
        store.configure(area: area, todo: nil, mode: .twentyFiveFive)
        store.start(area: area, todo: nil, modelContext: context, now: start)
        store.startBreak(modelContext: context, now: breakStart)

        #expect(notifications.breakFinishedDates.last == breakStart.addingTimeInterval(5 * 60))
        #expect(notifications.runningTooLong.last?.phase == .breakTime)
        #expect(notifications.runningTooLong.last?.fireDate == breakStart.addingTimeInterval(60 * 60))

        let focusScheduleCount = notifications.focusFinishedDates.count
        store.pause(modelContext: context, now: breakStart.addingTimeInterval(60))
        store.resume(modelContext: context, now: breakStart.addingTimeInterval(3 * 60))

        #expect(notifications.focusFinishedDates.count == focusScheduleCount)
        #expect(notifications.breakFinishedDates.last == breakStart.addingTimeInterval(7 * 60))
        #expect(notifications.runningTooLong.last?.phase == .breakTime)
        #expect(notifications.runningTooLong.last?.fireDate == breakStart.addingTimeInterval(62 * 60))
    }

    @Test @MainActor func applicationDataResetClearsAndPersistsTimerConfiguration() {
        let suiteName = "FlowTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let area = Area(name: "仕事", type: .neutral)
        let todo = Todo(title: "実装", area: area)
        let notifications = TestFlowNotificationService()
        let liveActivities = TestLiveActivityService()
        let store = ActiveFlowStore(
            defaults: defaults,
            notifications: notifications,
            liveActivities: liveActivities
        )
        store.configure(
            area: area,
            todo: todo,
            intent: "次の作業",
            mode: .fiftyTen
        )

        store.resetAfterApplicationDataReset()

        #expect(store.selectedAreaID == nil)
        #expect(store.selectedTodoID == nil)
        #expect(store.selectedMode == .twentyFiveFive)
        #expect(store.intent.isEmpty)
        #expect(store.phase == .idle)
        #expect(notifications.cancelCount == 1)
        #expect(notifications.clearBadgeCount == 1)
        #expect(liveActivities.endCount == 1)

        let restored = ActiveFlowStore(
            defaults: defaults,
            notifications: TestFlowNotificationService()
        )
        #expect(restored.selectedAreaID == nil)
        #expect(restored.selectedTodoID == nil)
        #expect(restored.selectedMode == .twentyFiveFive)
        #expect(restored.intent.isEmpty)
    }

    @Test @MainActor func idleSelectionMovesFromYesterdayToTodaysTaskInTheSameArea() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let yesterday = Date(timeIntervalSince1970: 1_800_000_000)
        let today = calendar.date(byAdding: .day, value: 1, to: yesterday)!
        let area = Area(name: "筋トレ", type: .habit)
        let oldTodo = Todo(title: "筋トレ B", area: area, scheduledDate: yesterday)
        let currentTodo = Todo(title: "筋トレ C", area: area, scheduledDate: today)
        let defaults = UserDefaults(suiteName: "FlowTests.\(UUID().uuidString)")!
        let store = ActiveFlowStore(defaults: defaults, notifications: TestFlowNotificationService())
        store.configure(area: area, todo: oldTodo)

        let changed = store.reconcileSelectedTodoForCurrentDay(
            todos: [oldTodo, currentTodo],
            areas: [area],
            now: today,
            calendar: calendar
        )

        #expect(changed)
        #expect(store.selectedAreaID == area.id)
        #expect(store.selectedTodoID == currentTodo.id)
    }

    @Test @MainActor func idleSelectionClearsYesterdayTaskWhenTodayHasNoTasks() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let yesterday = Date(timeIntervalSince1970: 1_800_000_000)
        let today = calendar.date(byAdding: .day, value: 1, to: yesterday)!
        let area = Area(name: "開発", type: .neutral)
        let oldTodo = Todo(title: "昨日の作業", area: area, scheduledDate: yesterday)
        let defaults = UserDefaults(suiteName: "FlowTests.\(UUID().uuidString)")!
        let store = ActiveFlowStore(defaults: defaults, notifications: TestFlowNotificationService())
        store.configure(area: area, todo: oldTodo)

        let changed = store.reconcileSelectedTodoForCurrentDay(
            todos: [oldTodo],
            areas: [area],
            now: today,
            calendar: calendar
        )

        #expect(changed)
        #expect(store.selectedAreaID == area.id)
        #expect(store.selectedTodoID == nil)
    }

    @Test @MainActor func runningFlowKeepsItsTaskAcrossTheDayBoundary() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let schema = Schema([Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext
        let yesterday = Date(timeIntervalSince1970: 1_800_000_000)
        let today = calendar.date(byAdding: .day, value: 1, to: yesterday)!
        let area = Area(name: "夜間作業", type: .neutral)
        let oldTodo = Todo(title: "継続中", area: area, scheduledDate: yesterday)
        let currentTodo = Todo(title: "今日の作業", area: area, scheduledDate: today)
        context.insert(area)
        context.insert(oldTodo)
        context.insert(currentTodo)
        let defaults = UserDefaults(suiteName: "FlowTests.\(UUID().uuidString)")!
        let store = ActiveFlowStore(defaults: defaults, notifications: TestFlowNotificationService())
        store.configure(area: area, todo: oldTodo)
        store.start(area: area, todo: oldTodo, modelContext: context, now: yesterday)

        let changed = store.reconcileSelectedTodoForCurrentDay(
            todos: [oldTodo, currentTodo],
            areas: [area],
            now: today,
            calendar: calendar
        )

        #expect(!changed)
        #expect(store.selectedTodoID == oldTodo.id)
        #expect(store.activeSession?.todo?.id == oldTodo.id)
    }

    @Test func terminalAlertsFollowCommittedCompletionAndDiscardWithoutLiveActivity() throws {
        let schema = Schema([Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let container = try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        ])
        let context = container.mainContext
        let area = Area(name: "Study", type: .neutral)
        context.insert(area)
        let suite = "FlowTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var ended: [(UUID, FlowActivityRuntimeStamp)] = []
        let store = ActiveFlowStore(
            defaults: defaults, notifications: TestFlowNotificationService(),
            endFlowAlerts: { id, stamp in
                #expect(!context.hasChanges)
                ended.append((id, stamp))
            }
        )
        let start = Date(timeIntervalSince1970: 300_000)
        store.start(area: area, todo: nil, modelContext: context, now: start)
        let first = try #require(store.activeSession)
        store.pause(modelContext: context, now: start.addingTimeInterval(90))
        store.finish(modelContext: context, now: start.addingTimeInterval(95))
        #expect(ended.isEmpty)
        #expect(store.completeResult(nil, modelContext: context, now: start.addingTimeInterval(100)))
        let completed = try #require(ended.first)
        #expect(completed.0 == first.id)
        #expect(completed.1.mutationID == first.runtimeVersion.mutationID)

        let restart = start.addingTimeInterval(110)
        store.start(area: area, todo: nil, modelContext: context, now: restart)
        let second = try #require(store.activeSession)
        let secondID = second.id
        let revision = second.runtimeRevision
        store.finish(modelContext: context, now: restart.addingTimeInterval(5))
        #expect(ended.count == 2)
        #expect(ended.last?.0 == secondID)
        #expect(ended.last?.1.revision == revision + 1)
    }

    @Test @MainActor func activeFlowPublishesLiveActivityContextAndPauseState() throws {
        let schema = Schema([Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext
        let start = Date(timeIntervalSince1970: 30_000)
        let area = Area(
            name: "開発",
            type: .neutral,
            symbolName: "💻",
            colorHex: "#34C759"
        )
        let todo = Todo(title: "Live Activity", area: area)
        let liveActivities = TestLiveActivityService()
        context.insert(area)
        context.insert(todo)

        let defaults = UserDefaults(suiteName: "FlowTests.\(UUID().uuidString)")!
        let store = ActiveFlowStore(
            defaults: defaults,
            notifications: TestFlowNotificationService(),
            liveActivities: liveActivities
        )
        store.configure(area: area, todo: todo, mode: .twentyFiveFive)
        store.start(area: area, todo: todo, modelContext: context, now: start)

        let started = try #require(liveActivities.started.last)
        #expect(started.taskEmoji == "💻")
        #expect(started.taskTitle == "Live Activity")
        #expect(started.areaName == "開発")
        #expect(started.areaColorHex == "#34C759")
        #expect(started.modeName == FlowMode.twentyFiveFive.displayName)
        #expect(started.status == .focus)
        #expect(started.remainingSeconds == 25 * 60)
        #expect(started.progress == 0)

        store.pause(modelContext: context, now: start.addingTimeInterval(5 * 60))

        let paused = try #require(liveActivities.updated.last)
        #expect(paused.status == .paused)
        #expect(paused.timerKind == .focus)
        #expect(paused.remainingSeconds == 20 * 60)
        #expect(abs(paused.progress - 0.2) < 0.000_001)

        store.destroy(modelContext: context, now: start.addingTimeInterval(5 * 60))
        #expect(liveActivities.endCount == 1)
    }

    @Test @MainActor func breakPublishesCountdownLiveActivityState() throws {
        let schema = Schema([Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext
        let start = Date(timeIntervalSince1970: 40_000)
        let breakStartedAt = start.addingTimeInterval(25 * 60)
        let area = Area(name: "読書", type: .habit, symbolName: "📚")
        let liveActivities = TestLiveActivityService()
        context.insert(area)

        let defaults = UserDefaults(suiteName: "FlowTests.\(UUID().uuidString)")!
        let store = ActiveFlowStore(
            defaults: defaults,
            notifications: TestFlowNotificationService(),
            liveActivities: liveActivities
        )
        store.configure(area: area, todo: nil, mode: .twentyFiveFive)
        store.start(area: area, todo: nil, modelContext: context, now: start)
        store.startBreak(modelContext: context, now: breakStartedAt)

        let resting = try #require(liveActivities.updated.last)
        #expect(resting.status == .breakTime)
        #expect(resting.timerKind == .breakTime)
        #expect(resting.taskTitle == "読書")
        #expect(resting.remainingSeconds == 5 * 60)
        #expect(resting.progress == 1)
        #expect(resting.plannedEndAt == breakStartedAt.addingTimeInterval(5 * 60))

        store.skipBreak(modelContext: context, now: breakStartedAt.addingTimeInterval(60))
        #expect(liveActivities.endCount >= 1)
    }

    @Test @MainActor func activeFlowPublishesLiveActivityOvertimeBoundaryOnce() throws {
        let schema = Schema([Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext
        let start = Date(timeIntervalSince1970: 45_000)
        let area = Area(name: "開発", type: .neutral, symbolName: "💻")
        let liveActivities = TestLiveActivityService()
        context.insert(area)

        let defaults = UserDefaults(suiteName: "FlowTests.\(UUID().uuidString)")!
        let store = ActiveFlowStore(
            defaults: defaults,
            notifications: TestFlowNotificationService(),
            liveActivities: liveActivities
        )
        store.configure(area: area, todo: nil, mode: .sprint)
        store.start(area: area, todo: nil, modelContext: context, now: start)

        let plannedEndAt = start.addingTimeInterval(12 * 60)
        store.refreshLiveActivityTimeBoundary(now: plannedEndAt)
        #expect(liveActivities.updated.isEmpty)

        store.refreshLiveActivityTimeBoundary(now: plannedEndAt.addingTimeInterval(1))
        let overtime = try #require(liveActivities.updated.last)
        #expect(overtime.remainingSeconds == -1)

        store.refreshLiveActivityTimeBoundary(now: plannedEndAt.addingTimeInterval(2))
        #expect(liveActivities.updated.count == 1)
    }

    @Test func persistedPausedFlowReconstructsExactTimerState() throws {
        let start = Date(timeIntervalSince1970: 50_000)
        let pausedAt = start.addingTimeInterval(8 * 60)
        let area = Area(name: "開発", type: .neutral)
        let session = FlowSession(
            area: area,
            mode: .twentyFiveFive,
            phase: .paused,
            status: .paused,
            startedAt: start,
            plannedEndAt: start.addingTimeInterval(25 * 60),
            plannedFocusDurationSeconds: 25 * 60,
            plannedBreakDurationSeconds: 5 * 60,
            pausedAt: pausedAt,
            phaseBeforePause: .focusing,
            wasPaused: true,
            updatedAt: pausedAt
        )

        let state = try #require(session.reconstructableTimerState)

        #expect(state.phase == .paused)
        #expect(state.pausedAt == pausedAt)
        #expect(state.phaseBeforePause == .focusing)
        #expect(state.plannedEndAt == start.addingTimeInterval(25 * 60))
        #expect(FlowTimerEngine().remainingSeconds(
            for: state,
            now: pausedAt.addingTimeInterval(10 * 60)
        ) == 17 * 60)
    }

    @Test @MainActor func activeFlowStoreAdoptsPersistedRuntimeFromAnotherClient() throws {
        let schema = Schema([Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext
        let start = Date(timeIntervalSince1970: 60_000)
        let area = Area(name: "開発", type: .neutral, symbolName: "💻")
        let todo = Todo(title: "同期", area: area)
        let session = FlowSession(
            area: area,
            todo: todo,
            mode: .twentyFiveFive,
            startedAt: start,
            plannedEndAt: start.addingTimeInterval(25 * 60),
            plannedFocusDurationSeconds: 25 * 60,
            plannedBreakDurationSeconds: 5 * 60,
            createdAt: start,
            updatedAt: start
        )
        context.insert(area)
        context.insert(todo)
        context.insert(session)
        try context.save()

        let defaults = UserDefaults(suiteName: "FlowTests.\(UUID().uuidString)")!
        let liveActivities = TestLiveActivityService()
        let store = ActiveFlowStore(
            defaults: defaults,
            notifications: TestFlowNotificationService(),
            liveActivities: liveActivities
        )

        store.synchronizeFromPersistence(
            modelContext: context,
            now: start.addingTimeInterval(4 * 60)
        )

        #expect(store.activeSession?.id == session.id)
        #expect(store.timerState?.startedAt == start)
        #expect(store.selectedAreaID == area.id)
        #expect(store.selectedTodoID == todo.id)
        #expect(store.selectedMode == .twentyFiveFive)
        #expect(liveActivities.updated.last?.taskTitle == "同期")
    }

    @Test @MainActor func activeFlowStoreAppliesNewerRemotePauseRevision() throws {
        let schema = Schema([Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext
        let start = Date(timeIntervalSince1970: 70_000)
        let pausedAt = start.addingTimeInterval(6 * 60)
        let area = Area(name: "開発", type: .neutral)
        let session = FlowSession(
            area: area,
            mode: .twentyFiveFive,
            startedAt: start,
            plannedEndAt: start.addingTimeInterval(25 * 60),
            plannedFocusDurationSeconds: 25 * 60,
            plannedBreakDurationSeconds: 5 * 60,
            createdAt: start,
            updatedAt: start
        )
        context.insert(area)
        context.insert(session)
        try context.save()

        let defaults = UserDefaults(suiteName: "FlowTests.\(UUID().uuidString)")!
        let store = ActiveFlowStore(
            defaults: defaults,
            notifications: TestFlowNotificationService()
        )
        store.synchronizeFromPersistence(modelContext: context, now: start)

        let pausedState = FlowTimerEngine().pause(
            try #require(session.reconstructableTimerState),
            now: pausedAt
        )
        session.apply(timerState: pausedState, now: pausedAt)
        try context.save()

        store.synchronizeFromPersistence(modelContext: context, now: pausedAt)

        #expect(store.phase == .paused)
        #expect(store.timerState?.pausedAt == pausedAt)
        #expect(store.timerState?.phaseBeforePause == .focusing)
    }

    @Test @MainActor func activeFlowStoreClearsRuntimeAfterRemoteCompletion() throws {
        let schema = Schema([Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext
        let start = Date(timeIntervalSince1970: 75_000)
        let completedAt = start.addingTimeInterval(12 * 60)
        let area = Area(name: "開発", type: .neutral)
        let session = FlowSession(
            area: area,
            mode: .sprint,
            startedAt: start,
            plannedEndAt: completedAt,
            plannedFocusDurationSeconds: 12 * 60,
            plannedBreakDurationSeconds: 3 * 60,
            createdAt: start,
            updatedAt: start
        )
        context.insert(area)
        context.insert(session)
        try context.save()

        let defaults = UserDefaults(suiteName: "FlowTests.\(UUID().uuidString)")!
        let liveActivities = TestLiveActivityService()
        let store = ActiveFlowStore(
            defaults: defaults,
            notifications: TestFlowNotificationService(),
            liveActivities: liveActivities
        )
        store.synchronizeFromPersistence(modelContext: context, now: start)
        #expect(store.activeSession?.id == session.id)

        session.complete(now: completedAt)
        try context.save()
        store.synchronizeFromPersistence(modelContext: context, now: completedAt)

        #expect(store.activeSession == nil)
        #expect(store.timerState == nil)
        #expect(liveActivities.endCount == 1)
    }

    @Test @MainActor func remotePersistenceChangeCancelsNotificationsWhilePollingIsStopped() async throws {
        let schema = AppModelContainerFactory.schema
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext
        let start = Date(timeIntervalSince1970: 77_000)
        let completedAt = start.addingTimeInterval(6 * 60)
        let area = Area(name: "開発", type: .neutral)
        let session = FlowSession(
            area: area,
            mode: .sprint,
            startedAt: start,
            plannedEndAt: start.addingTimeInterval(12 * 60),
            plannedFocusDurationSeconds: 12 * 60,
            plannedBreakDurationSeconds: 3 * 60,
            createdAt: start,
            updatedAt: start
        )
        context.insert(area)
        context.insert(session)
        try context.save()

        let defaults = UserDefaults(suiteName: "FlowTests.\(UUID().uuidString)")!
        let notifications = TestFlowNotificationService()
        let persistenceNotificationCenter = NotificationCenter()
        let store = ActiveFlowStore(
            defaults: defaults,
            notifications: notifications,
            persistenceNotificationCenter: persistenceNotificationCenter
        )
        store.beginSynchronization(modelContext: context, now: start)
        store.endSynchronization()
        let remoteContext = ModelContext(container)
        let remoteSession = try #require(remoteContext.fetch(FetchDescriptor<FlowSession>()).first)
        let pausedAt = start.addingTimeInterval(120)
        let pausedState = FlowTimerEngine().pause(
            try #require(remoteSession.reconstructableTimerState),
            now: pausedAt
        )
        remoteSession.apply(timerState: pausedState, now: pausedAt)
        try remoteContext.save()
        persistenceNotificationCenter.post(name: .NSPersistentStoreRemoteChange, object: nil)

        for _ in 0..<100 where store.phase != .paused {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(store.timerState?.pausedAt == pausedAt)
        let cancelCountBeforeRemoteCompletion = notifications.cancelCount

        remoteSession.complete(now: completedAt)
        try remoteContext.save()
        persistenceNotificationCenter.post(name: .NSPersistentStoreRemoteChange, object: nil)

        for _ in 0..<100 where store.timerState != nil {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(store.activeSession == nil)
        #expect(store.timerState == nil)
        #expect(notifications.cancelCount == cancelCountBeforeRemoteCompletion + 1)
    }

    @Test @MainActor func syncCoordinatorInterruptsOlderConcurrentActiveFlow() throws {
        let schema = Schema([Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext
        let start = Date(timeIntervalSince1970: 80_000)
        let conflictTime = start.addingTimeInterval(60)
        let area = Area(name: "開発", type: .neutral)
        let older = FlowSession(
            area: area,
            mode: .sprint,
            startedAt: start,
            plannedEndAt: start.addingTimeInterval(12 * 60),
            plannedFocusDurationSeconds: 12 * 60,
            plannedBreakDurationSeconds: 3 * 60,
            runtimeRevision: 1,
            createdAt: start,
            updatedAt: start
        )
        let newer = FlowSession(
            area: area,
            mode: .fiftyTen,
            startedAt: conflictTime,
            plannedEndAt: conflictTime.addingTimeInterval(50 * 60),
            plannedFocusDurationSeconds: 50 * 60,
            plannedBreakDurationSeconds: 10 * 60,
            runtimeRevision: 2,
            createdAt: conflictTime,
            updatedAt: conflictTime
        )
        context.insert(area)
        context.insert(older)
        // Old records with an unknown status still reconstruct an active timer.
        newer.statusRawValue = "legacy-active"
        context.insert(newer)
        try context.save()

        let defaults = UserDefaults(suiteName: "FlowTests.\(UUID().uuidString)")!
        let store = ActiveFlowStore(
            defaults: defaults,
            notifications: TestFlowNotificationService()
        )
        let resolvedAt = conflictTime.addingTimeInterval(5)

        store.synchronizeFromPersistence(modelContext: context, now: resolvedAt)

        #expect(store.activeSession?.id == newer.id)
        #expect(store.selectedMode == .fiftyTen)
        #expect(older.status == .interrupted)
        #expect(older.phase == .completed)
        #expect(older.endedAt == conflictTime)
        #expect(older.updatedAt == resolvedAt)
    }

    @Test func liveActivityTimeFormatterSupportsOvertime() {
        #expect(FlowLiveActivityFormatter.timeText(seconds: 65) == "01:05")
        #expect(FlowLiveActivityFormatter.timeText(seconds: -1) == "00:00")
        #expect(
            FlowLiveActivityFormatter.timeText(
                seconds: -1,
                allowsOvertime: true
            ) == "+00:01"
        )
    }

}

private final class TestFlowNotificationService: FlowNotificationService {
    private(set) var focusFinishedDates: [Date] = []
    private(set) var breakFinishedDates: [Date] = []
    private(set) var runningTooLong: [(phase: FlowNotificationPhase, fireDate: Date)] = []
    private(set) var cancelCount = 0
    private(set) var clearBadgeCount = 0

    func requestAuthorizationIfNeeded() {}
    func scheduleFocusFinished(mode: FlowMode, focusedSeconds: Int, fireDate: Date) {
        focusFinishedDates.append(fireDate)
    }
    func scheduleBreakFinished(fireDate: Date) {
        breakFinishedDates.append(fireDate)
    }
    func scheduleRunningTooLong(phase: FlowNotificationPhase, fireDate: Date) {
        runningTooLong.append((phase, fireDate))
    }
    func cancelPendingFlowNotifications() {
        cancelCount += 1
    }
    func clearBadge() {
        clearBadgeCount += 1
    }
}

private final class TestFlowUserNotificationCenter: FlowUserNotificationCenter {
    private(set) var requestedIdentifiers: [String] = []
    private(set) var pendingIdentifiers: Set<String> = []
    private(set) var removedPendingBatches: [[String]] = []
    private var addCompletions: [String: (@Sendable (Error?) -> Void)] = [:]

    func requestAuthorization(
        options: UNAuthorizationOptions,
        completionHandler: @escaping @Sendable (Bool, Error?) -> Void
    ) {
        completionHandler(true, nil)
    }

    func add(
        _ request: UNNotificationRequest,
        withCompletionHandler completionHandler: (@Sendable (Error?) -> Void)?
    ) {
        requestedIdentifiers.append(request.identifier)
        pendingIdentifiers.insert(request.identifier)
        addCompletions[request.identifier] = completionHandler
    }

    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {
        removedPendingBatches.append(identifiers)
        pendingIdentifiers.subtract(identifiers)
    }

    func removeDeliveredNotifications(withIdentifiers identifiers: [String]) {}

    func clearBadge() {}

    func completeAdd(for identifier: String, error: Error? = nil) {
        addCompletions.removeValue(forKey: identifier)?(error)
    }
}

@MainActor
private final class TestLiveActivityService: LiveActivityService {
    private(set) var started: [FlowLiveActivityContent] = []
    private(set) var updated: [FlowLiveActivityContent] = []
    private(set) var endCount = 0

    func start(content: FlowLiveActivityContent) {
        started.append(content)
    }

    func update(content: FlowLiveActivityContent) {
        updated.append(content)
    }

    func end() {
        endCount += 1
    }
}

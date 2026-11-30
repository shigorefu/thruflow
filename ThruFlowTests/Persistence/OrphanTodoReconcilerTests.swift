import Foundation
import SwiftData
import Testing
@testable import ThruFlow

@MainActor
struct OrphanTodoReconcilerTests {
    @Test func reconnectsGeneratedHabitOccurrenceFromItsUniqueTemplate() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let day = Date(timeIntervalSince1970: 4 * 86_400)
        let habit = dailyOccurrenceHabit(name: "Anki")
        let orphan = Todo(
            title: "",
            area: habit,
            priority: .high,
            scheduledDate: day
        )
        orphan.area = nil
        context.insert(habit)
        context.insert(orphan)
        try context.save()

        let result = try OrphanTodoReconciler(calendar: testCalendar()).reconcile(
            modelContext: context,
            now: day.addingTimeInterval(3_600)
        )

        #expect(result.reconnectedFromHistoryCount == 0)
        #expect(result.reconnectedFromHabitTemplateCount == 1)
        #expect(orphan.area?.id == habit.id)
        #expect(
            TaskBacklogBuilder(calendar: testCalendar())
                .build(todos: [orphan], now: day.addingTimeInterval(86_400))
                .overdue
                .isEmpty
        )
    }

    @Test func reconnectsOrphanWithUserDataFromFlowHistory() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let day = Date(timeIntervalSince1970: 5 * 86_400)
        let area = Area(name: "仕事", type: .neutral)
        let orphan = Todo(title: "設計", area: area, scheduledDate: day)
        let session = FlowSession(
            area: area,
            todo: orphan,
            mode: .sprint,
            startedAt: day,
            plannedEndAt: day.addingTimeInterval(720),
            plannedFocusDurationSeconds: 720,
            plannedBreakDurationSeconds: 180
        )
        orphan.area = nil
        context.insert(area)
        context.insert(orphan)
        context.insert(session)
        try context.save()

        let result = try OrphanTodoReconciler(calendar: testCalendar()).reconcile(
            modelContext: context,
            now: day.addingTimeInterval(3_600)
        )

        #expect(result.reconnectedFromHistoryCount == 1)
        #expect(result.reconnectedFromHabitTemplateCount == 0)
        #expect(orphan.area?.id == area.id)
    }

    @Test func ambiguousOrphanIsNotGuessedAndDoesNotAppearAsOther() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let day = Date(timeIntervalSince1970: 6 * 86_400)
        let firstHabit = dailyOccurrenceHabit(name: "Anki")
        let secondHabit = dailyOccurrenceHabit(name: "運動")
        let orphan = Todo(
            title: "",
            area: firstHabit,
            priority: .high,
            scheduledDate: day
        )
        orphan.area = nil
        context.insert(firstHabit)
        context.insert(secondHabit)
        context.insert(orphan)
        try context.save()

        let result = try OrphanTodoReconciler(calendar: testCalendar()).reconcile(
            modelContext: context,
            now: day.addingTimeInterval(3_600)
        )

        #expect(!result.changed)
        #expect(orphan.area == nil)
        #expect(!TodayTodoFilter(calendar: testCalendar()).includes(orphan, on: day))
        #expect(!TaskCalendarFilter.all.includes(orphan))
        #expect(
            TaskBacklogBuilder(calendar: testCalendar())
                .build(todos: [orphan], now: day.addingTimeInterval(86_400))
                .overdue
                .isEmpty
        )
    }

    @Test func reconcilesLinkedMinuteDuplicatesWithoutAnyOrphans() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let day = Date(timeIntervalSince1970: 4 * 86_400)
        let area = dailyOccurrenceHabit(name: "筋トレ")
        area.goalSchedule = .weeklyCount
        area.goalUnit = .minutes
        area.goalTarget = 40
        let first = Todo(title: "筋トレ", area: area, measurement: .minutes,
                         plannedAmount: 40, scheduledDate: day, createdAt: day)
        let duplicate = Todo(title: "筋トレ", area: area, measurement: .minutes,
                             plannedAmount: 40, scheduledDate: day.addingTimeInterval(60),
                             createdAt: day.addingTimeInterval(60))
        let manual = Todo(title: "筋トレ", area: area, habitOccurrence: false, scheduledDate: day)
        let otherArea = dailyOccurrenceHabit(name: "筋トレ")
        let unrelated = Todo(title: "筋トレ", area: otherArea, scheduledDate: day)
        context.insert(area)
        context.insert(otherArea)
        for todo in [first, duplicate, manual, unrelated] { context.insert(todo) }
        let session = FlowSession(
            area: area, todo: duplicate, mode: .sprint, startedAt: day,
            plannedEndAt: day.addingTimeInterval(1_500),
            plannedFocusDurationSeconds: 1_500, plannedBreakDurationSeconds: 300
        )
        session.actualFocusDurationSeconds = 1_500
        session.complete(now: day.addingTimeInterval(1_500))
        context.insert(session)
        try context.save()

        let reconciler = OrphanTodoReconciler(calendar: testCalendar())
        let result = try reconciler.reconcile(modelContext: context, now: day.addingTimeInterval(2_000))
        #expect(result.changed)
        #expect(result.reconnectedFromHistoryCount == 0)
        #expect(result.reconnectedFromHabitTemplateCount == 0)
        #expect(result.reconciledHabitDuplicates)
        #expect(first.isDeleted)
        #expect(!duplicate.isDeleted)
        #expect(!manual.isDeleted)
        #expect(!unrelated.isDeleted)
        #expect(session.todo?.id == duplicate.id)
        #expect(duplicate.actualProgress == 25)
        #expect(duplicate.recordedFocusSeconds == 1_500)
        #expect(try !reconciler.reconcile(modelContext: context, now: day.addingTimeInterval(3_000)).changed)
        let reloaded = try ModelContext(container).fetch(FetchDescriptor<Todo>())
        #expect(reloaded.filter { !$0.isDeleted && $0.isHabitOccurrence && $0.area?.id == area.id }.count == 1)
    }

    @Test func historyIndexKeepsUniqueAreasAndCrossSourceConflictsDistinct() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let day = Date(timeIntervalSince1970: 7 * 86_400)
        let firstArea = Area(name: "First", type: .neutral)
        let secondArea = Area(name: "Second", type: .neutral)
        context.insert(firstArea)
        context.insert(secondArea)
        let unique = Todo(title: "Unique", area: firstArea, scheduledDate: day, updatedAt: day)
        let conflicting = Todo(title: "Conflicting", area: firstArea, scheduledDate: day, updatedAt: day)
        let missing = Todo(title: "Missing", area: firstArea, scheduledDate: day, updatedAt: day)
        for todo in [unique, conflicting, missing] {
            todo.area = nil
            context.insert(todo)
        }
        let uniqueSession = insertHistory(in: context, todo: unique, area: firstArea, day: day)
        _ = insertHistory(in: context, todo: unique, area: firstArea, day: day)
        _ = insertHistory(in: context, todo: conflicting, area: firstArea, day: day)
        let emptySession = insertHistory(in: context, todo: missing, area: firstArea, day: day)
        emptySession.area = nil
        let otherSource = insertHistory(in: context, todo: nil, area: secondArea, day: day)
        let otherArea = FlowSegment(session: otherSource, area: secondArea, todo: conflicting,
                                    startedAt: day, startFocusSeconds: 0)
        let repeatedArea = FlowSegment(session: otherSource, area: firstArea, todo: conflicting,
                                       startedAt: day, startFocusSeconds: 0)
        let matchingArea = FlowSegment(session: uniqueSession, area: firstArea, todo: unique,
                                       startedAt: day, startFocusSeconds: 0)
        let nilArea = FlowSegment(session: emptySession, area: firstArea, todo: missing,
                                  startedAt: day, startFocusSeconds: 0)
        nilArea.area = nil
        for segment in [otherArea, repeatedArea, matchingArea, nilArea] { context.insert(segment) }
        otherSource.resolvedSegments = [otherArea, repeatedArea]
        uniqueSession.resolvedSegments = [matchingArea]
        emptySession.resolvedSegments = [nilArea]
        try context.save()
        let now = day.addingTimeInterval(3_600)

        let result = try OrphanTodoReconciler(calendar: testCalendar()).reconcile(modelContext: context, now: now)

        #expect(result.reconnectedFromHistoryCount == 1)
        #expect(result.reconnectedFromHabitTemplateCount == 0)
        #expect(!result.reconciledHabitDuplicates)
        #expect(unique.area?.id == firstArea.id)
        #expect(unique.updatedAt == now)
        #expect(conflicting.area == nil)
        #expect(conflicting.updatedAt == day)
        #expect(missing.area == nil)
        #expect(missing.updatedAt == day)
        #expect([unique, conflicting, missing].allSatisfy { $0.scheduledDate == day })
    }

    @Test func aLaterHistoryImportCanRepairAnEarlierMissingOrphan() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let day = Date(timeIntervalSince1970: 8 * 86_400)
        let area = Area(name: "Work", type: .neutral)
        let orphan = Todo(title: "Preserved", area: area, scheduledDate: day, updatedAt: day)
        orphan.area = nil
        context.insert(area)
        context.insert(orphan)
        try context.save()
        let reconciler = OrphanTodoReconciler(calendar: testCalendar())
        #expect(try !reconciler.reconcile(modelContext: context, now: day).changed)
        #expect(orphan.area == nil)

        let writer = ModelContext(container)
        let importedTodo = try #require(writer.fetch(FetchDescriptor<Todo>()).first { $0.id == orphan.id })
        let importedArea = try #require(writer.fetch(FetchDescriptor<Area>()).first { $0.id == area.id })
        _ = insertHistory(in: writer, todo: importedTodo, area: importedArea, day: day)
        try writer.save()
        let now = day.addingTimeInterval(3_600)
        let reader = ModelContext(container)
        let result = try reconciler.reconcile(modelContext: reader, now: now)
        let repairedOrphan = try #require(reader.fetch(FetchDescriptor<Todo>()).first { $0.id == orphan.id })

        #expect(result.reconnectedFromHistoryCount == 1)
        #expect(repairedOrphan.area?.id == area.id)
        #expect(repairedOrphan.scheduledDate == day)
        #expect(repairedOrphan.updatedAt == now)
        #expect(try !reconciler.reconcile(modelContext: reader, now: now.addingTimeInterval(60)).changed)
        #expect(repairedOrphan.updatedAt == now)
        #expect(!reader.hasChanges)
    }

    @Test func historyReattachmentStillRepairsANewHabitCollision() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let day = Date(timeIntervalSince1970: 9 * 86_400)
        let area = dailyOccurrenceHabit(name: "Reading")
        area.goalUnit = .minutes
        area.goalTarget = 10
        let first = Todo(title: "", area: area, habitOccurrence: true, measurement: .minutes,
                         plannedAmount: 10, scheduledDate: day, createdAt: day.addingTimeInterval(-60))
        let orphan = Todo(title: "Recorded", area: area, habitOccurrence: true, measurement: .minutes,
                          plannedAmount: 10, scheduledDate: day, createdAt: day)
        orphan.area = nil
        context.insert(area)
        context.insert(first)
        context.insert(orphan)
        let session = insertHistory(in: context, todo: orphan, area: area, day: day)
        session.actualFocusDurationSeconds = 600
        session.complete(now: day.addingTimeInterval(600))
        try context.save()
        #expect(!HabitTodoReconciler(calendar: testCalendar()).hasDuplicateOccurrences(in: [first, orphan]))
        let now = day.addingTimeInterval(3_600)

        let result = try OrphanTodoReconciler(calendar: testCalendar()).reconcile(modelContext: context, now: now)

        #expect(result.reconnectedFromHistoryCount == 1)
        #expect(result.reconciledHabitDuplicates)
        #expect(first.isDeleted)
        #expect(!orphan.isDeleted)
        #expect(orphan.area?.id == area.id)
        #expect(orphan.scheduledDate == day)
        #expect(session.todo?.id == orphan.id)
        #expect(orphan.recordedFocusSeconds == 600)
        #expect(orphan.actualProgress == 10)
        #expect(area.recordedFocusSeconds == 600)
    }

    @discardableResult
    private func insertHistory(in context: ModelContext, todo: Todo?, area: Area, day: Date) -> FlowSession {
        let session = FlowSession(area: area, todo: todo, mode: .sprint,
                                  startedAt: day, plannedEndAt: day.addingTimeInterval(720),
                                  plannedFocusDurationSeconds: 720, plannedBreakDurationSeconds: 180)
        context.insert(session)
        return session
    }

    private func dailyOccurrenceHabit(name: String) -> Area {
        Area(
            name: name,
            type: .habit,
            goalTarget: 1,
            goalPeriod: .daily,
            goalUnit: .occurrences,
            goalSchedule: .everyDay
        )
    }

    private func testCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([
            Area.self,
            Todo.self,
            FlowSession.self,
            FlowSegment.self,
            FlowBreak.self,
        ])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: [configuration])
    }
}

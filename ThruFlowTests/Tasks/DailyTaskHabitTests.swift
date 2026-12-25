#if THRUFLOW_LOCAL_BETA
import Foundation
import SwiftData
import Testing
@testable import ThruFlow

@MainActor
struct DailyTaskHabitTests {
    private let calendar = Calendar.current

    @Test func undatedTaskStartsOnLogicalDayAndGeneratesIndependentDatedWork() throws {
        let container = AppModelContainerFactory.make()
        defer { withExtendedLifetime(container) {} }
        let context = container.mainContext
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 1, day: 6, hour: 2)))
        let boundary = AppDayBoundary(hour: 4)
        let today = boundary.day(containing: now, calendar: calendar)
        let tomorrow = try #require(calendar.date(byAdding: .day, value: 1, to: today))
        let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: today))
        let area = Area(name: "A", type: .neutral)
        let project = Project(name: "P", area: area)
        context.insert(project)
        let service = TaskEditingService()
        let template = try service.save(
            draft: TodoDraft(title: "Practice", area: area, project: project, measurement: .minutes,
                             plannedAmount: 12, actualProgress: 12, scheduledDate: nil),
            modelContext: context, now: now
        )
        var draft = TodoDraft(todo: template)
        draft.repeatsDaily = true
        try service.save(draft: draft, editing: template, modelContext: context, dayBoundary: boundary, now: now)
        #expect(template.scheduledDate == today)
        #expect(template.isTaskHabitTemplate)
        #expect(template.isCompleted)
        let generator = HabitTodoMaterializer(calendar: calendar, dayBoundary: boundary)
        // A windowed dashboard need not contain the old, completed template.
        for _ in 0..<2 {
            try generator.materialize(areas: [area], dates: [yesterday, today, tomorrow, tomorrow],
                                      modelContext: context, now: now, knownTodos: [], reconcilesDuplicates: false)
        }
        let tasks = try context.fetch(FetchDescriptor<Todo>())
        #expect(tasks.count == 2)
        let fresh = try #require(tasks.first { $0.id != template.id })
        #expect(fresh.taskHabitOwnerID == template.id)
        #expect(!fresh.canEditTaskHabit)
        #expect(fresh.scheduledDate == tomorrow)
        #expect(fresh.measurement == .minutes)
        #expect(fresh.plannedAmount == 12)
        #expect(fresh.project?.id == project.id)
        #expect(fresh.actualProgress == 0)
        #expect(!fresh.isCompleted)
        #expect(fresh.completedAt == nil)
        let later = try #require(calendar.date(byAdding: .day, value: 40, to: today))
        let bounded = try generator.supplementalTaskHabits(days: [later], today: later, in: context)
        #expect(bounded.map(\.id) == [template.id])
        #expect(try generator.supplementalTaskHabits(days: [yesterday], today: today, in: context).isEmpty)
        template.softDelete(now: now)
        try context.save()
        try generator.materialize(areas: [area], dates: [later], modelContext: context, now: later,
                                  knownTodos: [], reconcilesDuplicates: false)
        #expect(try context.fetchCount(FetchDescriptor<Todo>()) == 2)
    }

    @Test func stoppingPreservesHistoryAndRollsBackOnFailedSave() throws {
        let container = AppModelContainerFactory.make()
        defer { withExtendedLifetime(container) {} }
        let context = container.mainContext
        let today = calendar.startOfDay(for: .now)
        let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: today))
        let tomorrow = try #require(calendar.date(byAdding: .day, value: 1, to: today))
        let area = Area(name: "A", type: .neutral)
        context.insert(area)
        let service = TaskEditingService()
        let original = try service.save(
            draft: TodoDraft(title: "Read", area: area, repeatsDaily: true, scheduledDate: yesterday),
            modelContext: context, now: yesterday
        )
        let generator = HabitTodoMaterializer(calendar: calendar)
        try generator.materialize(areas: [area], dates: [today, tomorrow], modelContext: context, now: today)
        let rows = try context.fetch(FetchDescriptor<Todo>())
        let done = try #require(rows.first { $0.scheduledDate == today })
        let future = try #require(rows.first { $0.scheduledDate == tomorrow })
        done.setCompleted(true, now: today)
        try context.save()
        var draft = TodoDraft(todo: original)
        draft.repeatsDaily = false
        enum Failure: Error { case save }
        #expect(throws: Failure.self) {
            try TaskEditingService(saveChanges: { _ in throw Failure.save }).save(
                draft: draft, editing: original, modelContext: context, now: today
            )
        }
        #expect(original.isTaskHabitTemplate)
        #expect(!future.isDeleted)
        try service.save(draft: draft, editing: original, modelContext: context, now: today)
        #expect(!original.isHabitOccurrence)
        #expect(done.isCompleted && !done.isDeleted)
        #expect(future.isDeleted)
        try generator.materialize(areas: [area], dates: [tomorrow], modelContext: context, now: today)
        let remaining = try context.fetch(FetchDescriptor<Todo>()).filter { !$0.isDeleted }
        #expect(Set(remaining.map(\.id)) == Set([original.id, done.id]))
    }

    @Test func namesDoNotMergeTaskOwnersOrOverrideLegacyHabitsAndExternalTasks() throws {
        let container = AppModelContainerFactory.make()
        defer { withExtendedLifetime(container) {} }
        let context = container.mainContext
        let area = Area(name: "A", type: .habit)
        let today = calendar.startOfDay(for: .now)
        let legacy = Todo(title: "Read", area: area, habitOccurrence: true, scheduledDate: today)
        let external = Todo(title: "Read", area: area, habitOccurrence: false, scheduledDate: today)
        external.externalTaskLinkRawValue = "{}"
        context.insert(legacy)
        context.insert(external)
        try context.save()
        let service = TaskEditingService()
        for row in [legacy, external] {
            var draft = TodoDraft(todo: row)
            draft.repeatsDaily = true
            try service.save(draft: draft, editing: row, modelContext: context)
            #expect(!row.canEditTaskHabit)
            #expect(row.taskHabitOwnerID == nil)
        }
        let draft = TodoDraft(title: "Read", area: area, repeatsDaily: true, scheduledDate: today)
        let first = try service.save(draft: draft, modelContext: context)
        let second = try service.save(draft: draft, modelContext: context)
        let reconciler = HabitTodoReconciler(calendar: calendar)
        #expect(!reconciler.hasDuplicateOccurrences(in: [legacy, external, first, second]))
        let duplicate = Todo(title: "Read", area: area, habitOccurrence: true, scheduledDate: today)
        duplicate.habitOwnerKeyRawValue = "daily:\(first.id)"
        duplicate.setCompleted(true, now: today)
        context.insert(duplicate)
        let result = reconciler.reconcile(todos: [legacy, first, second, duplicate], sessions: [], segments: [])
        #expect(result.canonicalTodos.map(\.id) == [first.id])
        #expect(first.isTaskHabitTemplate && first.isCompleted)
        #expect(duplicate.isDeleted)
    }
}
#endif

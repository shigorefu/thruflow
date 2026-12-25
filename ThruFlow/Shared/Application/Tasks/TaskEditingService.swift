import Foundation
import SwiftData

enum TaskEditingError: Error {
    case validation([TodoValidationError])
}

/// The save boundary for manually created Tasks and native Task editors.
/// Presentation callbacks belong to callers and must run only after this returns.
@MainActor
struct TaskEditingService {
    private let saveChanges: (ModelContext) throws -> Void

    init(saveChanges: @escaping (ModelContext) throws -> Void = { try $0.save() }) {
        self.saveChanges = saveChanges
    }

    func validationErrors(for draft: TodoDraft, editing todo: Todo? = nil) -> [TodoValidationError] {
        let draft = effectiveDraft(draft, editing: todo)
        var errors = TodoValidator().validate(draft)
        if let project = draft.project {
            let retainingAssignment = todo?.project?.id == project.id && todo?.area?.id == draft.area?.id
            if !retainingAssignment {
                if project.area?.id != draft.area?.id || project.area == nil {
                    errors.append(.projectAreaMismatch)
                } else if !project.isAvailableForNewTasks {
                    errors.append(.unavailableProject)
                }
            }
        }
        return errors
    }

    @discardableResult
    func save(
        draft: TodoDraft,
        editing todo: Todo? = nil,
        modelContext: ModelContext,
        dayBoundary: AppDayBoundary = .midnight,
        now: Date = .now
    ) throws -> Todo {
        let draft = effectiveDraft(draft, editing: todo)
        let errors = validationErrors(for: draft, editing: todo)
        guard errors.isEmpty else { throw TaskEditingError.validation(errors) }

        let previousCompletionIDs = Set(todo?.externalTaskLink?.completionChanges?.map(\.id) ?? [])
        let journal = EditorMutationJournal(modelContext: modelContext)
        if let todo { journal.capture(todo) }
        do {
            let area = try resolvedArea(draft.area, modelContext: modelContext, now: now)
            let plannedAmount = draft.measurement == .checkbox ? nil : draft.plannedAmount
            let actualProgress = draft.measurement == .checkbox
                ? min(max(draft.actualProgress, 0), 1) : draft.actualProgress
            let savedTodo: Todo
            if let todo {
                todo.update(
                    title: draft.trimmedTitle, notes: draft.trimmedNotes, hashtags: draft.hashtags,
                    area: area, measurement: draft.measurement, priority: draft.priority,
                    isRoomIfPossible: draft.priority == .low && draft.isRoomIfPossible,
                    plannedAmount: plannedAmount, actualProgress: actualProgress,
                    scheduledDate: draft.scheduledDate, deadline: draft.deadline, now: now
                )
                todo.project = draft.project
                todo.setTiming(minutes: draft.scheduledTimeMinutes, reminderEnabled: draft.reminderEnabled, now: now)
                savedTodo = todo
            } else {
                var descriptor = FetchDescriptor<Todo>(sortBy: [SortDescriptor(\Todo.sortIndex)])
                descriptor.fetchLimit = 1
                let sortIndex = (try modelContext.fetch(descriptor).first?.sortIndex ?? 0) - 1
                let status = TodoProgressCalculator().status(
                    measurement: draft.measurement, plannedAmount: plannedAmount,
                    actualProgress: actualProgress
                )
                let created = Todo(
                    title: draft.trimmedTitle, notes: draft.trimmedNotes, hashtags: draft.hashtags,
                    area: area, project: draft.project, habitOccurrence: false, measurement: draft.measurement,
                    priority: draft.priority,
                    isRoomIfPossible: draft.priority == .low && draft.isRoomIfPossible,
                    plannedAmount: plannedAmount, actualProgress: actualProgress, status: status,
                    completedAt: status == .completed ? now : nil,
                    scheduledDate: draft.scheduledDate,
                    scheduledTimeMinutes: draft.scheduledTimeMinutes, reminderEnabled: draft.reminderEnabled,
                    deadline: draft.deadline,
                    sortIndex: sortIndex, createdAt: now, updatedAt: now
                )
                modelContext.insert(created)
                savedTodo = created
            }
#if THRUFLOW_LOCAL_BETA
            if savedTodo.canEditTaskHabit && savedTodo.isTaskHabitTemplate != draft.repeatsDaily {
                let today = dayBoundary.day(containing: now, calendar: .current)
                if draft.repeatsDaily {
                    savedTodo.habitOccurrence = true
                    savedTodo.habitOwnerKeyRawValue = "task:\(savedTodo.id)"
                    if savedTodo.scheduledDate == nil { savedTodo.scheduledDate = today }
                } else {
                    try stopDailyHabit(savedTodo, today: today, now: now, context: modelContext, journal: journal)
                }
            }
#endif
            try saveChanges(modelContext)
            if savedTodo.measurement == .checkbox,
               savedTodo.externalTaskLink?.completionChanges?.contains(where: { !previousCompletionIDs.contains($0.id) }) == true {
                ConnectorUserActionCenter.taskCompletionCommitted(todoIDs: [savedTodo.id], modelContext: modelContext)
            }
            return savedTodo
        } catch {
            journal.restore(modelContext: modelContext)
            throw error
        }
    }

#if THRUFLOW_LOCAL_BETA
    private func stopDailyHabit(
        _ template: Todo, today: Date, now: Date, context: ModelContext, journal: EditorMutationJournal
    ) throws {
        let owner = "task:\(template.id)"
        let daily = "daily:\(template.id)"
        let matches = FetchDescriptor<Todo>(predicate: #Predicate {
            $0.habitOwnerKeyRawValue == owner || $0.habitOwnerKeyRawValue == daily
        })
        for occurrence in try context.fetch(matches) {
            guard occurrence.id != template.id, occurrence.taskHabitOwnerID == template.id,
                  let date = occurrence.scheduledDate, date > today, !Calendar.current.isDate(date, inSameDayAs: today),
                  !occurrence.isDeleted, !occurrence.isArchived, !occurrence.isCompleted,
                  occurrence.actualProgress == 0, occurrence.recordedFocusSeconds == 0,
                  (occurrence.flowSessions?.isEmpty ?? true), (occurrence.flowSegments?.isEmpty ?? true)
            else { continue }
            journal.capture(occurrence)
            occurrence.softDelete(now: now)
        }
        template.habitOccurrence = false
        template.habitOwnerKeyRawValue = nil
    }
#endif

    private func effectiveDraft(_ draft: TodoDraft, editing todo: Todo?) -> TodoDraft {
        guard let todo, todo.isHabitOccurrence else { return draft }
        var result = draft
        // A generated occurrence keeps its Area-owned structure and schedule.
        result.area = todo.area
        result.project = todo.project
        result.measurement = todo.measurement
        result.plannedAmount = todo.plannedAmount
        result.priority = todo.priority
        result.isRoomIfPossible = todo.isRoomIfPossible
        result.scheduledDate = todo.scheduledDate
        result.deadline = todo.deadline
        return result
    }

    private func resolvedArea(_ area: Area?, modelContext: ModelContext, now: Date) throws -> Area {
        if let area { return area }
        let areas = try modelContext.fetch(FetchDescriptor<Area>())
        if let inbox = DefaultAreas.existingTaskInbox(in: areas) { return inbox }
        let inbox = DefaultAreas.makeTaskInbox(now: now)
        modelContext.insert(inbox)
        return inbox
    }
}

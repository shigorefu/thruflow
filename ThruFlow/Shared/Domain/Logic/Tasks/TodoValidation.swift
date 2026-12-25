//
//  TodoValidation.swift
//  ThruFlow
//
//

import Foundation

/// The first occurrence is also the template. Later occurrences must never
/// become templates, even when their ordinary task titles happen to match.
extension Todo {
    nonisolated var taskHabitOwnerID: UUID? {
        guard habitOccurrence == true, externalTaskLinkRawValue == nil,
              let key = habitOwnerKeyRawValue else { return nil }
        if key.hasPrefix("task:") { return UUID(uuidString: String(key.dropFirst(5))) }
        if key.hasPrefix("daily:") { return UUID(uuidString: String(key.dropFirst(6))) }
        return nil
    }

    nonisolated var isTaskHabitTemplate: Bool {
        habitOwnerKeyRawValue?.hasPrefix("task:") == true && taskHabitOwnerID == id
    }

    nonisolated var canEditTaskHabit: Bool {
        externalTaskLinkRawValue == nil && !isArchived && !isDeleted &&
            (!isHabitOccurrence || isTaskHabitTemplate)
    }
}

struct TodoDraft {
    var title: String
    var notes: String
    var hashtags: [String]
    var area: Area?
    var project: Project?
    var measurement: TodoMeasurement
    var priority: TodoPriority
    var isRoomIfPossible: Bool
    var repeatsDaily: Bool
    var plannedAmount: Int?
    var actualProgress: Int
    var scheduledDate: Date?
    var scheduledTimeMinutes: Int?
    var reminderEnabled: Bool
    var deadline: Date?

    init(
        title: String = "",
        notes: String = "",
        hashtags: [String] = [],
        area: Area? = nil,
        project: Project? = nil,
        measurement: TodoMeasurement = .checkbox,
        priority: TodoPriority = .medium,
        isRoomIfPossible: Bool = false,
        repeatsDaily: Bool = false,
        plannedAmount: Int? = nil,
        actualProgress: Int = 0,
        scheduledDate: Date? = .now,
        scheduledTimeMinutes: Int? = nil,
        reminderEnabled: Bool = false,
        deadline: Date? = nil
    ) {
        self.title = title
        self.notes = notes
        self.hashtags = TodoHashtagNormalizer.normalize(hashtags)
        self.area = area
        self.project = project
        self.measurement = measurement
        self.priority = priority
        self.isRoomIfPossible = isRoomIfPossible
        self.repeatsDaily = repeatsDaily
        self.plannedAmount = plannedAmount
        self.actualProgress = actualProgress
        self.scheduledDate = scheduledDate
        self.scheduledTimeMinutes = scheduledTimeMinutes
        self.reminderEnabled = reminderEnabled
        self.deadline = deadline
    }

    init(todo: Todo) {
        self.title = todo.title
        self.notes = todo.notes ?? ""
        self.hashtags = todo.hashtags
        self.area = todo.area
        self.project = todo.project
        self.measurement = todo.measurement
        self.priority = todo.priority
        self.isRoomIfPossible = todo.isRoomIfPossible
        self.repeatsDaily = todo.isTaskHabitTemplate
        self.plannedAmount = todo.plannedAmount
        self.actualProgress = todo.actualProgress
        self.scheduledDate = todo.scheduledDate
        self.scheduledTimeMinutes = todo.scheduledTimeMinutes
        self.reminderEnabled = todo.reminderEnabled
        self.deadline = todo.deadline
    }

    var trimmedTitle: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var trimmedNotes: String? {
        let value = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}

enum TodoValidationError: Error, Equatable, LocalizedError {
    case invalidPlannedAmount
    case invalidScheduledTime
    case invalidActualProgress
    case unavailableProject
    case projectAreaMismatch

    var errorDescription: String? {
        switch self {
        case .invalidScheduledTime:
            String(localized: "時刻は00:00から23:59で指定してください。")
        case .invalidPlannedAmount:
            String(localized: "予定量は1以上にしてください。")
        case .unavailableProject:
            String(localized: "進行中のプロジェクトを選んでください。")
        case .projectAreaMismatch:
            String(localized: "選択した分野のプロジェクトを選んでください。")
        case .invalidActualProgress:
            String(localized: "進捗は0以上にしてください。")
        }
    }
}

struct TodoValidator {
    func validate(_ draft: TodoDraft) -> [TodoValidationError] {
        var errors: [TodoValidationError] = []

        if draft.measurement != .checkbox, (draft.plannedAmount ?? 0) <= 0 {
            errors.append(.invalidPlannedAmount)
        }

        if draft.actualProgress < 0 {
            errors.append(.invalidActualProgress)
        }

        if let minutes = draft.scheduledTimeMinutes, !(0..<1440).contains(minutes) {
            errors.append(.invalidScheduledTime)
        }

        return errors
    }
}

//
//  Todo.swift
//  ThruFlow
//
//

import Foundation
import SwiftData

enum TodoMeasurement: String, CaseIterable, Codable, Identifiable {
    case checkbox
    case focusBlocks
    case minutes

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .checkbox:
            String(localized: "チェック")
        case .focusBlocks:
            String(localized: "集中ブロック")
        case .minutes:
            String(localized: "分単位")
        }
    }
}

enum TodoPriority: String, CaseIterable, Codable, Identifiable {
    case high
    case medium
    case low

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .high:
            String(localized: "高")
        case .medium:
            String(localized: "中")
        case .low:
            String(localized: "低")
        }
    }
}

enum TodoStatus: String, CaseIterable, Codable, Identifiable {
    case active
    case completed
    case archived

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .active:
            String(localized: "進行中")
        case .completed:
            String(localized: "完了済み")
        case .archived:
            String(localized: "アーカイブ済み")
        }
    }
}

@Model
final class Todo {
    var id: UUID = UUID()
    var title: String = ""
    var notes: String?
    var hashtagsRawValue: String?
    /// Optional scalar for additive local-store and CloudKit migration.
    var externalTaskLinkRawValue: String? = nil
    /// Nil preserves classification of records created before this field existed.
    var habitOccurrence: Bool? = nil
    /// Stable owner while CloudKit relationships are still resolving; nil is legacy.
    var habitOwnerKeyRawValue: String? = nil
    /// Persisted as `direction` for SwiftData and CloudKit compatibility.
    var project: Project?
    var direction: Area?
    var measurementRawValue: String = TodoMeasurement.checkbox.rawValue
    var priorityRawValue: String = TodoPriority.medium.rawValue
    var isRoomIfPossible: Bool = false
    var plannedAmount: Int?
    var actualProgress: Int = 0
    var focusDurationSeconds: Int?
    var statusRawValue: String = TodoStatus.active.rawValue
    var completedAt: Date?
    var scheduledDate: Date?
    /// Local wall-clock minutes, separate from the calendar-day assignment.
    var scheduledTimeMinutes: Int? = nil
    var reminderEnabled: Bool = false
    /// Tracks explicit timing edits, independently of progress and Habit materialization.
    var scheduledTimeUpdatedAt: Date? = nil
    var deadline: Date?
    var sortIndex: Int = 0
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var archivedAt: Date?
    var deletedAt: Date?
    @Relationship(inverse: \FlowSession.todo)
    var flowSessions: [FlowSession]?
    @Relationship(inverse: \FlowSegment.todo)
    var flowSegments: [FlowSegment]?

    init(
        id: UUID = UUID(),
        title: String,
        notes: String? = nil,
        hashtags: [String] = [],
        area: Area,
        project: Project? = nil,
        habitOccurrence: Bool? = nil,
        measurement: TodoMeasurement = .checkbox,
        priority: TodoPriority = .medium,
        isRoomIfPossible: Bool = false,
        plannedAmount: Int? = nil,
        actualProgress: Int = 0,
        focusDurationSeconds: Int? = nil,
        status: TodoStatus = .active,
        completedAt: Date? = nil,
        scheduledDate: Date? = nil,
        scheduledTimeMinutes: Int? = nil,
        reminderEnabled: Bool = false,
        deadline: Date? = nil,
        sortIndex: Int = 0,
        createdAt: Date = .now,
        updatedAt: Date = .now,
        archivedAt: Date? = nil,
        deletedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.notes = notes
        self.hashtagsRawValue = TodoHashtagCodec.encode(hashtags)
        self.direction = area
        self.project = project
        self.habitOccurrence = habitOccurrence
        self.habitOwnerKeyRawValue = habitOccurrence == true
            ? project.map { "project:\($0.id)" } ?? "area:\(area.id)" : nil
        self.measurementRawValue = measurement.rawValue
        self.priorityRawValue = priority.rawValue
        self.isRoomIfPossible = isRoomIfPossible
        self.plannedAmount = plannedAmount
        self.actualProgress = actualProgress
        self.focusDurationSeconds = focusDurationSeconds
        self.statusRawValue = status.rawValue
        self.completedAt = completedAt
        self.scheduledDate = scheduledDate
        self.scheduledTimeMinutes = scheduledDate == nil ? nil : scheduledTimeMinutes
        self.reminderEnabled = scheduledDate != nil && scheduledTimeMinutes != nil && reminderEnabled
        self.scheduledTimeUpdatedAt = self.scheduledTimeMinutes == nil ? nil : updatedAt
        self.deadline = deadline
        self.sortIndex = sortIndex
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.archivedAt = archivedAt
        self.deletedAt = deletedAt
    }


    var area: Area? {
        get { direction }
        set {
            direction = newValue
            // Explicit reclassification must not leave a known cross-Area link.
            // A missing imported Project parent may still arrive through CloudKit.
            if let projectAreaID = project?.area?.id, projectAreaID != newValue?.id {
                project = nil
            }
        }
    }

    var isHabitOccurrence: Bool {
        guard externalTaskLinkRawValue == nil, habitOccurrence != false else { return false }
        if habitOccurrence == true, habitOwnerKeyRawValue != nil { return true }
        if project != nil { return habitOccurrence == true }
        return area?.type == .habit
    }

    var taskType: AreaType {
        isHabitOccurrence ? .habit : (area?.type == .nice ? .nice : .neutral)
    }

    /// A task has exactly one visible group, including daily Habits in Inbox.
    var taskGroupType: AreaType {
#if THRUFLOW_LOCAL_BETA
        taskType == .habit ? .habit : .neutral
#else
        taskType
#endif
    }

    var measurement: TodoMeasurement {
        get { TodoMeasurement(rawValue: measurementRawValue) ?? .checkbox }
        set { measurementRawValue = newValue.rawValue }
    }

    var hashtags: [String] {
        get { TodoHashtagCodec.decode(hashtagsRawValue) }
        set { hashtagsRawValue = TodoHashtagCodec.encode(newValue) }
    }

    var externalTaskLink: ExternalTaskLink? {
        guard let externalTaskLinkRawValue else { return nil }
        return try? ExternalTaskLink.decode(externalTaskLinkRawValue)
    }

    var priority: TodoPriority {
        get { TodoPriority(rawValue: priorityRawValue) ?? .medium }
        set {
            priorityRawValue = newValue.rawValue
            if newValue != .low {
                isRoomIfPossible = false
            }
        }
    }

    var status: TodoStatus {
        get { TodoStatus(rawValue: statusRawValue) ?? .active }
        set { statusRawValue = newValue.rawValue }
    }

    var isArchived: Bool {
        archivedAt != nil || status == .archived
    }

    var isDeleted: Bool {
        deletedAt != nil
    }

    var isCompleted: Bool {
        status == .completed
    }

    var recordedFocusSeconds: Int {
        get { max(0, focusDurationSeconds ?? 0) }
        set { focusDurationSeconds = max(0, newValue) }
    }

    @discardableResult
    func rename(to candidate: String, now: Date = .now) -> Bool {
        let normalizedTitle = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedTitle.isEmpty, normalizedTitle != title else { return false }
        title = normalizedTitle
        updatedAt = now
        return true
    }

    func update(
        title: String,
        notes: String?,
        hashtags: [String],
        area: Area,
        measurement: TodoMeasurement,
        priority: TodoPriority,
        isRoomIfPossible: Bool,
        plannedAmount: Int?,
        actualProgress: Int,
        scheduledDate: Date?,
        deadline: Date?,
        now: Date = .now
    ) {
        let wasCompleted = isCompleted
        defer { enqueueExternalCompletion(ifChangedFrom: wasCompleted, now: now) }
        self.title = title
        self.notes = notes
        self.hashtags = hashtags
        self.area = area
        self.measurement = measurement
        self.priority = priority
        self.isRoomIfPossible = priority == .low && isRoomIfPossible
        self.plannedAmount = plannedAmount
        self.actualProgress = actualProgress
        self.scheduledDate = scheduledDate
        if scheduledDate == nil {
            setTiming(minutes: nil, reminderEnabled: false, now: now)
        }
        self.deadline = deadline
        let nextStatus = TodoProgressCalculator().status(
            measurement: measurement,
            plannedAmount: plannedAmount,
            actualProgress: actualProgress
        )
        updateCompletionDate(for: nextStatus, now: now)
        self.status = nextStatus
        updatedAt = now
    }

    func setCompleted(_ completed: Bool, now: Date = .now) {
        let wasCompleted = isCompleted
        defer { enqueueExternalCompletion(ifChangedFrom: wasCompleted, now: now) }
        switch measurement {
        case .checkbox:
            actualProgress = completed ? 1 : 0
            status = completed ? .completed : .active
        case .focusBlocks, .minutes:
            if completed {
                actualProgress = max(actualProgress, plannedAmount ?? 1)
                status = .completed
            } else {
                status = .active
            }
        }

        updateCompletionDate(for: status, now: now)
        updatedAt = now
    }

    @discardableResult
    func setManuallyCompleted(_ completed: Bool, now: Date = .now) -> Bool {
        guard measurement == .checkbox else { return false }
        setCompleted(completed, now: now)
        return true
    }

    func setProgress(_ value: Int, now: Date = .now) {
        let wasCompleted = isCompleted
        defer { enqueueExternalCompletion(ifChangedFrom: wasCompleted, now: now) }
        actualProgress = max(0, value)
        let nextStatus = TodoProgressCalculator().status(
            measurement: measurement,
            plannedAmount: plannedAmount,
            actualProgress: actualProgress
        )
        updateCompletionDate(for: nextStatus, now: now)
        status = nextStatus
        updatedAt = now
    }

    func archive(now: Date = .now) {
        archivedAt = now
        status = .archived
        updatedAt = now
    }

    func softDelete(now: Date = .now) {
        deletedAt = now
        updatedAt = now
    }

    func reschedule(to date: Date?, now: Date = .now) {
        scheduledDate = date
        if date == nil {
            setTiming(minutes: nil, reminderEnabled: false, now: now)
        }
        updatedAt = now
    }

    func setTiming(minutes: Int?, reminderEnabled: Bool, now: Date = .now) {
        let minutes = scheduledDate == nil ? nil : minutes
        let reminder = minutes != nil && reminderEnabled
        guard scheduledTimeMinutes != minutes || self.reminderEnabled != reminder else { return }
        scheduledTimeMinutes = minutes
        self.reminderEnabled = reminder
        scheduledTimeUpdatedAt = now
        updatedAt = now
    }

    func setSortIndex(_ value: Int, now: Date = .now) {
        sortIndex = value
        updatedAt = now
    }

    func addFocusDuration(seconds: Int, now: Date = .now) {
        recordedFocusSeconds += max(0, seconds)
        updatedAt = now
    }

    func setMemo(_ memo: String?, now: Date = .now) {
        let trimmed = memo?.trimmingCharacters(in: .whitespacesAndNewlines)
        notes = trimmed?.isEmpty == true ? nil : trimmed
        updatedAt = now
    }

    private func enqueueExternalCompletion(ifChangedFrom previous: Bool, now: Date) {
        guard measurement == .checkbox, previous != isCompleted,
              !isDeleted, !isArchived, var link = externalTaskLink,
              link.supersededByTodoID == nil else { return }
        var changes = link.completionChanges ?? []
        changes.append(ConnectorCompletionChange(isCompleted: isCompleted, createdAt: now))
        link.completionChanges = changes
        // Encoding these primitive fields cannot expose credentials.
        if let encoded = try? link.encoded() { externalTaskLinkRawValue = encoded }
    }

    private func updateCompletionDate(for nextStatus: TodoStatus, now: Date) {
        if nextStatus == .completed {
            completedAt = completedAt ?? now
        } else {
            completedAt = nil
        }
    }
}

extension Todo {
    static func sample(area: Area = .sample) -> Todo {
        Todo(
            title: String(localized: "発表資料を作る"),
            notes: String(localized: "最初の構成を整理する"),
            area: area,
            measurement: .focusBlocks,
            plannedAmount: 3,
            scheduledDate: .now
        )
    }
}

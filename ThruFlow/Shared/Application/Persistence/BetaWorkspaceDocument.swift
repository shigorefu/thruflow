#if THRUFLOW_LOCAL_BETA
import Foundation
import SwiftData

/// Wire format for the isolated test server. To-many inverses are represented
/// once by their owning rows' UUIDs, never by SwiftData's store-local IDs.
/// Default JSONEncoder Dates use seconds since 2001-01-01 00:00:00 UTC.
nonisolated struct BetaWorkspaceDocument: Codable, Sendable {
    enum Failure: Error { case unsafeContext, occupied, invalidDocument }

    let version: Int
    private let areas: [AreaRow]
    private let projects: [ProjectRow]
    private let tasks: [TodoRow]
    private let sessions: [FlowSessionRow]
    private let segments: [FlowSegmentRow]
    private let breaks: [FlowBreakRow]
    private let activities: [DayActivityRow]
    private let intervals: [ActivityIntervalRow]

    static let empty = BetaWorkspaceDocument()

    private init() {
        version = 2
        areas = []
        projects = []
        tasks = []
        sessions = []
        segments = []
        breaks = []
        activities = []
        intervals = []
    }

    @MainActor private static func checkProjection(_ context: ModelContext) throws {
        let configurations = context.container.configurations
        guard !configurations.isEmpty, configurations.allSatisfy(\.isStoredInMemoryOnly),
              !context.hasChanges else { throw Failure.unsafeContext }
    }

    @MainActor init(reading context: ModelContext) throws {
        try Self.checkProjection(context)
        version = 2
        areas = try context.fetch(FetchDescriptor<Area>()).map { AreaRow($0) }.sorted(by: Self.precedes)
        projects = try context.fetch(FetchDescriptor<Project>()).map { ProjectRow($0) }.sorted(by: Self.precedes)
        tasks = try context.fetch(FetchDescriptor<Todo>()).map { TodoRow($0) }.sorted(by: Self.precedes)
        sessions = try context.fetch(FetchDescriptor<FlowSession>()).map { FlowSessionRow($0) }.sorted(by: Self.precedes)
        segments = try context.fetch(FetchDescriptor<FlowSegment>()).map { FlowSegmentRow($0) }.sorted(by: Self.precedes)
        breaks = try context.fetch(FetchDescriptor<FlowBreak>()).map { FlowBreakRow($0) }.sorted(by: Self.precedes)
        activities = try context.fetch(FetchDescriptor<DayActivity>()).map { DayActivityRow($0) }.sorted(by: Self.precedes)
        intervals = try context.fetch(FetchDescriptor<ActivityInterval>()).map { ActivityIntervalRow($0) }.sorted(by: Self.precedes)
        try validate()
    }

    private static func precedes<T: Identifiable>(_ lhs: T, _ rhs: T) -> Bool where T.ID == UUID {
        lhs.id < rhs.id
    }

    private func validate() throws {
        func identifiers<T: Identifiable>(_ rows: [T]) throws -> Set<UUID> where T.ID == UUID {
            let result = Set(rows.map(\.id))
            guard result.count == rows.count else { throw Failure.invalidDocument }
            return result
        }
        let areaIDs = try identifiers(areas)
        let projectIDs = try identifiers(projects)
        let taskIDs = try identifiers(tasks)
        let sessionIDs = try identifiers(sessions)
        let activityIDs = try identifiers(activities)
        _ = try identifiers(segments)
        _ = try identifiers(breaks)
        _ = try identifiers(intervals)
        // Scalar series IDs, break links and archived activity tags may refer
        // to deleted history. Preserve them without manufacturing new rows.
        guard version == 2,
              projects.compactMap(\.areaID).allSatisfy(areaIDs.contains),
              tasks.compactMap(\.areaID).allSatisfy(areaIDs.contains),
              tasks.compactMap(\.projectID).allSatisfy(projectIDs.contains),
              sessions.compactMap(\.areaID).allSatisfy(areaIDs.contains),
              sessions.compactMap(\.taskID).allSatisfy(taskIDs.contains),
              segments.compactMap(\.areaID).allSatisfy(areaIDs.contains),
              segments.compactMap(\.taskID).allSatisfy(taskIDs.contains),
              segments.compactMap(\.sessionID).allSatisfy(sessionIDs.contains),
              intervals.allSatisfy({ activityIDs.contains($0.activityID) && ($0.endedAt ?? $0.startedAt) >= $0.startedAt }),
              intervals.lazy.filter({ $0.endedAt == nil }).prefix(2).count < 2
        else { throw Failure.invalidDocument }
    }

    @MainActor func restore(into context: ModelContext) throws {
        try Self.checkProjection(context)
        try validate()
        guard try context.fetchCount(FetchDescriptor<Area>()) == 0,
              try context.fetchCount(FetchDescriptor<Project>()) == 0,
              try context.fetchCount(FetchDescriptor<Todo>()) == 0,
              try context.fetchCount(FetchDescriptor<FlowSession>()) == 0,
              try context.fetchCount(FetchDescriptor<FlowSegment>()) == 0,
              try context.fetchCount(FetchDescriptor<FlowBreak>()) == 0,
              try context.fetchCount(FetchDescriptor<DayActivity>()) == 0,
              try context.fetchCount(FetchDescriptor<ActivityInterval>()) == 0
        else { throw Failure.occupied }

        // Construct detached rows first. Initializers require nonoptional
        // parents, but the persistence schema permits nil. Any temporary parent
        // is detached before insertion so a missing relationship stays nil.
        let areaMap = Dictionary(uniqueKeysWithValues: areas.map { ($0.id, $0.make()) })
        let projectMap = Dictionary(uniqueKeysWithValues: projects.map { row in
            (row.id, row.make(area: row.areaID.flatMap { areaMap[$0] }))
        })
        let taskMap = Dictionary(uniqueKeysWithValues: tasks.map { row in
            (row.id, row.make(area: row.areaID.flatMap { areaMap[$0] },
                              project: row.projectID.flatMap { projectMap[$0] }))
        })
        let sessionMap = Dictionary(uniqueKeysWithValues: sessions.map { row in
            (row.id, row.make(area: row.areaID.flatMap { areaMap[$0] },
                              task: row.taskID.flatMap { taskMap[$0] }))
        })
        let activityMap = Dictionary(uniqueKeysWithValues: activities.map { ($0.id, $0.make()) })
        do {
            for value in areaMap.values { context.insert(value) }
            for value in projectMap.values { context.insert(value) }
            for value in taskMap.values { context.insert(value) }
            for value in sessionMap.values { context.insert(value) }
            for row in segments {
                context.insert(row.make(session: row.sessionID.flatMap { sessionMap[$0] },
                                        area: row.areaID.flatMap { areaMap[$0] },
                                        task: row.taskID.flatMap { taskMap[$0] }))
            }
            for row in breaks { context.insert(row.make()) }
            for value in activityMap.values { context.insert(value) }
            for row in intervals {
                guard let activity = activityMap[row.activityID] else { throw Failure.invalidDocument }
                context.insert(row.make(activity: activity))
            }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    private nonisolated struct AreaRow: Codable, Sendable, Identifiable {
        let id: UUID
        let name: String
        let systemRoleRawValue: String?
        let typeRawValue: String
        let symbolName: String
        let colorHex: String
        let goalTarget: Int?
        let goalPeriodRawValue: String?
        let goalUnitRawValue: String?
        let goalScheduleRawValue: String?
        let weeklyTargetCount: Int?
        let weekdayMask: Int?
        let minimumRestDays: Int?
        let focusDurationSeconds: Int?
        let habitPausePeriodsRawValue: String?
        let sortIndex: Int
        let createdAt: Date
        let updatedAt: Date
        let archivedAt: Date?

        @MainActor init(_ value: Area) {
            id = value.id
            name = value.name
            systemRoleRawValue = value.systemRoleRawValue
            typeRawValue = value.typeRawValue
            symbolName = value.symbolName
            colorHex = value.colorHex
            goalTarget = value.goalTarget
            goalPeriodRawValue = value.goalPeriodRawValue
            goalUnitRawValue = value.goalUnitRawValue
            goalScheduleRawValue = value.goalScheduleRawValue
            weeklyTargetCount = value.weeklyTargetCount
            weekdayMask = value.weekdayMask
            minimumRestDays = value.minimumRestDays
            focusDurationSeconds = value.focusDurationSeconds
            habitPausePeriodsRawValue = value.habitPausePeriodsRawValue
            sortIndex = value.sortIndex
            createdAt = value.createdAt
            updatedAt = value.updatedAt
            archivedAt = value.archivedAt
        }

        @MainActor func make() -> Area {
            let value = Area(id: id, name: name, type: .neutral)
            value.systemRoleRawValue = systemRoleRawValue
            value.typeRawValue = typeRawValue
            value.symbolName = symbolName
            value.colorHex = colorHex
            value.goalTarget = goalTarget
            value.goalPeriodRawValue = goalPeriodRawValue
            value.goalUnitRawValue = goalUnitRawValue
            value.goalScheduleRawValue = goalScheduleRawValue
            value.weeklyTargetCount = weeklyTargetCount
            value.weekdayMask = weekdayMask
            value.minimumRestDays = minimumRestDays
            value.focusDurationSeconds = focusDurationSeconds
            value.habitPausePeriodsRawValue = habitPausePeriodsRawValue
            value.sortIndex = sortIndex
            value.createdAt = createdAt
            value.updatedAt = updatedAt
            value.archivedAt = archivedAt
            return value
        }
    }

    private nonisolated struct ProjectRow: Codable, Sendable, Identifiable {
        let id: UUID
        let name: String
        let notes: String?
        let habitSettingsRawValue: String?
        let createdAt: Date
        let updatedAt: Date
        let completedAt: Date?
        let areaID: UUID?

        @MainActor init(_ value: Project) {
            id = value.id
            name = value.name
            notes = value.notes
            habitSettingsRawValue = value.habitSettingsRawValue
            createdAt = value.createdAt
            updatedAt = value.updatedAt
            completedAt = value.completedAt
            areaID = value.direction?.id
        }

        @MainActor func make(area: Area?) -> Project {
            let value = Project(id: id, name: name, area: area ?? Area(name: "", type: .neutral))
            value.notes = notes
            value.habitSettingsRawValue = habitSettingsRawValue
            value.createdAt = createdAt
            value.updatedAt = updatedAt
            value.completedAt = completedAt
            if area == nil { value.direction = nil }
            return value
        }
    }

    private nonisolated struct TodoRow: Codable, Sendable, Identifiable {
        let id: UUID
        let title: String
        let notes: String?
        let hashtagsRawValue: String?
        let externalTaskLinkRawValue: String?
        let habitOccurrence: Bool?
        let habitOwnerKeyRawValue: String?
        let projectID: UUID?
        let areaID: UUID?
        let measurementRawValue: String
        let priorityRawValue: String
        let isRoomIfPossible: Bool
        let plannedAmount: Int?
        let actualProgress: Int
        let focusDurationSeconds: Int?
        let statusRawValue: String
        let completedAt: Date?
        let scheduledDate: Date?
        let scheduledTimeMinutes: Int?
        let reminderEnabled: Bool
        let scheduledTimeUpdatedAt: Date?
        let deadline: Date?
        let sortIndex: Int
        let createdAt: Date
        let updatedAt: Date
        let archivedAt: Date?
        let deletedAt: Date?

        @MainActor init(_ value: Todo) {
            id = value.id
            title = value.title
            notes = value.notes
            hashtagsRawValue = value.hashtagsRawValue
            externalTaskLinkRawValue = value.externalTaskLinkRawValue
            habitOccurrence = value.habitOccurrence
            habitOwnerKeyRawValue = value.habitOwnerKeyRawValue
            projectID = value.project?.id
            areaID = value.direction?.id
            measurementRawValue = value.measurementRawValue
            priorityRawValue = value.priorityRawValue
            isRoomIfPossible = value.isRoomIfPossible
            plannedAmount = value.plannedAmount
            actualProgress = value.actualProgress
            focusDurationSeconds = value.focusDurationSeconds
            statusRawValue = value.statusRawValue
            completedAt = value.completedAt
            scheduledDate = value.scheduledDate
            scheduledTimeMinutes = value.scheduledTimeMinutes
            reminderEnabled = value.reminderEnabled
            scheduledTimeUpdatedAt = value.scheduledTimeUpdatedAt
            deadline = value.deadline
            sortIndex = value.sortIndex
            createdAt = value.createdAt
            updatedAt = value.updatedAt
            archivedAt = value.archivedAt
            deletedAt = value.deletedAt
        }

        @MainActor func make(area: Area?, project: Project?) -> Todo {
            let value = Todo(id: id, title: title, area: area ?? Area(name: "", type: .neutral), project: project)
            value.notes = notes
            value.hashtagsRawValue = hashtagsRawValue
            value.externalTaskLinkRawValue = externalTaskLinkRawValue
            value.habitOccurrence = habitOccurrence
            value.habitOwnerKeyRawValue = habitOwnerKeyRawValue
            if area == nil { value.direction = nil }
            value.measurementRawValue = measurementRawValue
            value.priorityRawValue = priorityRawValue
            value.isRoomIfPossible = isRoomIfPossible
            value.plannedAmount = plannedAmount
            value.actualProgress = actualProgress
            value.focusDurationSeconds = focusDurationSeconds
            value.statusRawValue = statusRawValue
            value.completedAt = completedAt
            value.scheduledDate = scheduledDate
            value.scheduledTimeMinutes = scheduledTimeMinutes
            value.reminderEnabled = reminderEnabled
            value.scheduledTimeUpdatedAt = scheduledTimeUpdatedAt
            value.deadline = deadline
            value.sortIndex = sortIndex
            value.createdAt = createdAt
            value.updatedAt = updatedAt
            value.archivedAt = archivedAt
            value.deletedAt = deletedAt
            return value
        }
    }

    private nonisolated struct FlowSessionRow: Codable, Sendable, Identifiable {
        let id: UUID
        let seriesID: UUID?
        let recordingDeviceID: String?
        let areaID: UUID?
        let taskID: UUID?
        let intent: String
        let result: String?
        let modeRawValue: String
        let phaseRawValue: String
        let statusRawValue: String
        let startedAt: Date
        let plannedEndAt: Date
        let endedAt: Date?
        let plannedFocusDurationSeconds: Int
        let actualFocusDurationSeconds: Int?
        let plannedBreakDurationSeconds: Int
        let accumulatedPauseDurationSeconds: Int
        let pausedAt: Date?
        let phaseBeforePauseRawValue: String?
        let completedAt: Date?
        let breakStartedAt: Date?
        let wasPaused: Bool
        let interruptionCount: Int
        let runtimeRevision: Int
        let runtimeMutationID: UUID
        let createdAt: Date
        let updatedAt: Date

        @MainActor init(_ value: FlowSession) {
            id = value.id
            seriesID = value.seriesID
            recordingDeviceID = value.recordingDeviceID
            areaID = value.direction?.id
            taskID = value.todo?.id
            intent = value.intent
            result = value.result
            modeRawValue = value.modeRawValue
            phaseRawValue = value.phaseRawValue
            statusRawValue = value.statusRawValue
            startedAt = value.startedAt
            plannedEndAt = value.plannedEndAt
            endedAt = value.endedAt
            plannedFocusDurationSeconds = value.plannedFocusDurationSeconds
            actualFocusDurationSeconds = value.actualFocusDurationSeconds
            plannedBreakDurationSeconds = value.plannedBreakDurationSeconds
            accumulatedPauseDurationSeconds = value.accumulatedPauseDurationSeconds
            pausedAt = value.pausedAt
            phaseBeforePauseRawValue = value.phaseBeforePauseRawValue
            completedAt = value.completedAt
            breakStartedAt = value.breakStartedAt
            wasPaused = value.wasPaused
            interruptionCount = value.interruptionCount
            runtimeRevision = value.runtimeRevision
            runtimeMutationID = value.runtimeMutationID
            createdAt = value.createdAt
            updatedAt = value.updatedAt
        }

        @MainActor func make(area: Area?, task: Todo?) -> FlowSession {
            let value = FlowSession(
                id: id, area: area ?? Area(name: "", type: .neutral), todo: task, mode: .twentyFiveFive,
                startedAt: startedAt, plannedEndAt: plannedEndAt,
                plannedFocusDurationSeconds: plannedFocusDurationSeconds, plannedBreakDurationSeconds: plannedBreakDurationSeconds
            )
            value.seriesID = seriesID
            value.recordingDeviceID = recordingDeviceID
            if area == nil { value.direction = nil }
            value.intent = intent
            value.result = result
            value.modeRawValue = modeRawValue
            value.phaseRawValue = phaseRawValue
            value.statusRawValue = statusRawValue
            value.endedAt = endedAt
            value.actualFocusDurationSeconds = actualFocusDurationSeconds
            value.accumulatedPauseDurationSeconds = accumulatedPauseDurationSeconds
            value.pausedAt = pausedAt
            value.phaseBeforePauseRawValue = phaseBeforePauseRawValue
            value.completedAt = completedAt
            value.breakStartedAt = breakStartedAt
            value.wasPaused = wasPaused
            value.interruptionCount = interruptionCount
            value.runtimeRevision = runtimeRevision
            value.runtimeMutationID = runtimeMutationID
            value.createdAt = createdAt
            value.updatedAt = updatedAt
            return value
        }
    }

    private nonisolated struct FlowSegmentRow: Codable, Sendable, Identifiable {
        let id: UUID
        let sessionID: UUID?
        let areaID: UUID?
        let taskID: UUID?
        let startedAt: Date
        let endedAt: Date?
        let startFocusSeconds: Int
        let endFocusSeconds: Int?
        let createdAt: Date

        @MainActor init(_ value: FlowSegment) {
            id = value.id
            sessionID = value.session?.id
            areaID = value.direction?.id
            taskID = value.todo?.id
            startedAt = value.startedAt
            endedAt = value.endedAt
            startFocusSeconds = value.startFocusSeconds
            endFocusSeconds = value.endFocusSeconds
            createdAt = value.createdAt
        }

        @MainActor func make(session: FlowSession?, area: Area?, task: Todo?) -> FlowSegment {
            let value = FlowSegment(
                id: id, session: session ?? FlowSession(
                    area: Area(name: "", type: .neutral), mode: .twentyFiveFive,
                    startedAt: startedAt, plannedEndAt: startedAt,
                    plannedFocusDurationSeconds: 0, plannedBreakDurationSeconds: 0
                ),
                area: area ?? Area(name: "", type: .neutral), todo: task, startedAt: startedAt,
                startFocusSeconds: startFocusSeconds
            )
            if session == nil { value.session = nil }
            if area == nil { value.direction = nil }
            value.endedAt = endedAt
            value.startFocusSeconds = startFocusSeconds
            value.endFocusSeconds = endFocusSeconds
            value.createdAt = createdAt
            return value
        }
    }

    private nonisolated struct FlowBreakRow: Codable, Sendable, Identifiable {
        let id: UUID
        let seriesID: UUID
        let previousSessionID: UUID
        let nextSessionID: UUID?
        let startedAt: Date
        let timerStoppedAt: Date?
        let connectedUntil: Date?
        let adjustedEndAt: Date?
        let plannedDurationSeconds: Int
        let isLongBreak: Bool
        let createdAt: Date
        let updatedAt: Date
        let deletedAt: Date?

        @MainActor init(_ value: FlowBreak) {
            id = value.id
            seriesID = value.seriesID
            previousSessionID = value.previousSessionID
            nextSessionID = value.nextSessionID
            startedAt = value.startedAt
            timerStoppedAt = value.timerStoppedAt
            connectedUntil = value.connectedUntil
            adjustedEndAt = value.adjustedEndAt
            plannedDurationSeconds = value.plannedDurationSeconds
            isLongBreak = value.isLongBreak
            createdAt = value.createdAt
            updatedAt = value.updatedAt
            deletedAt = value.deletedAt
        }

        @MainActor func make() -> FlowBreak {
            let value = FlowBreak(
                id: id, seriesID: seriesID, previousSessionID: previousSessionID,
                nextSessionID: nextSessionID, startedAt: startedAt, timerStoppedAt: timerStoppedAt,
                connectedUntil: connectedUntil, adjustedEndAt: adjustedEndAt, plannedDurationSeconds: plannedDurationSeconds,
                isLongBreak: isLongBreak, createdAt: createdAt, updatedAt: updatedAt, deletedAt: deletedAt
            )
            value.plannedDurationSeconds = plannedDurationSeconds
            return value
        }
    }

    private nonisolated struct DayActivityRow: Codable, Sendable, Identifiable {
        let id: UUID
        let name: String
        let symbol: String
        let areaID: UUID?
        let createdAt: Date

        @MainActor init(_ value: DayActivity) {
            id = value.id
            name = value.name
            symbol = value.symbol
            areaID = value.areaID
            createdAt = value.createdAt
        }

        @MainActor func make() -> DayActivity {
            let value = DayActivity(name: name, symbol: symbol, areaID: areaID)
            value.id = id
            value.createdAt = createdAt
            return value
        }
    }

    private nonisolated struct ActivityIntervalRow: Codable, Sendable, Identifiable {
        let id: UUID
        let activityID: UUID
        let name: String
        let symbol: String
        let areaID: UUID?
        let startedAt: Date
        let endedAt: Date?

        @MainActor init(_ value: ActivityInterval) {
            id = value.id
            activityID = value.activityID
            name = value.name
            symbol = value.symbol
            areaID = value.areaID
            startedAt = value.startedAt
            endedAt = value.endedAt
        }

        @MainActor func make(activity: DayActivity) -> ActivityInterval {
            let value = ActivityInterval(activity: activity, at: startedAt)
            value.id = id
            value.name = name
            value.symbol = symbol
            value.areaID = areaID
            value.endedAt = endedAt
            return value
        }
    }
}
#endif

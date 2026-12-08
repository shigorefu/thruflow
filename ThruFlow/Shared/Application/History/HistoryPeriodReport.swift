import Foundation

/// The same exact period and search scope feeds summary and breakdown presentations.
struct HistoryReportInput: Hashable {
    let interval: DateInterval
    let calendar: Calendar
    let dayBoundaryHour: Int
    let searchText: String

    var isSearching: Bool { DatabaseSearchQuery(text: searchText).isActive }
}

@MainActor
struct HistoryPeriodReport {
    let snapshot: DayHistorySnapshot
    let taskSummaries: [DayHistoryTaskSummary]
    let areaSummaries: [DayHistoryAreaSummary]
    let tasksByArea: [UUID?: [DayHistoryTaskSummary]]
    let areaOnlyFlows: [UUID: [DayHistoryFlow]]

    init(input: HistoryReportInput, sessions: [FlowSession], todos: [Todo]) {
        let snapshot: DayHistorySnapshot
        if input.isSearching {
            snapshot = DatabaseSearchBuilder(calendar: input.calendar).historySnapshot(
                query: input.searchText, sessions: sessions, todos: todos
            )
        } else {
            snapshot = DayHistoryBuilder(
                calendar: input.calendar,
                dayBoundary: AppDayBoundary(hour: input.dayBoundaryHour)
            ).build(interval: input.interval, sessions: sessions, todos: todos)
        }
        self.init(snapshot: snapshot)
    }

    init(snapshot: DayHistorySnapshot) {
        self.snapshot = snapshot
        taskSummaries = snapshot.taskSummaries
        areaSummaries = snapshot.areaSummaries(taskSummaries: taskSummaries)
        tasksByArea = Dictionary(grouping: taskSummaries.filter { $0.todo != nil }, by: \.areaID)
        areaOnlyFlows = Dictionary(grouping: snapshot.flows.filter { $0.todoID == nil }, by: \.areaID)
    }
}

/// Includes relationships used by projections, whose changes need not touch a session timestamp.
struct HistoryDataRevision: Hashable {
    private let sessions: [Record]
    private let breaks: [Record]
    private let todos: [Record]
    private let areas: [Record]
    private let projects: [Record]
    private let contexts: [Context]
    private let segments: [Segment]

    @MainActor
    init(sessions: [FlowSession], breaks: [FlowBreak], todos: [Todo]) {
        self.sessions = sessions.map { Record(id: $0.id, updatedAt: $0.updatedAt) }
        self.breaks = breaks.map { Record(id: $0.id, updatedAt: $0.updatedAt) }
        let segments = sessions.flatMap(\.resolvedSegments)
        let linkedTodos = todos + sessions.compactMap(\.todo) + segments.compactMap(\.todo)
        let linkedAreas = linkedTodos.compactMap(\.area)
            + sessions.compactMap(\.area) + segments.compactMap(\.area)
        self.todos = Self.records(linkedTodos.map { Record(id: $0.id, updatedAt: $0.updatedAt) })
        areas = Self.records(linkedAreas.map { Record(id: $0.id, updatedAt: $0.updatedAt) })
        projects = Self.records(linkedTodos.compactMap(\.project).map { Record(id: $0.id, updatedAt: $0.updatedAt) })
        contexts = sessions.map { Context(id: $0.id, todoID: $0.todo?.id, areaID: $0.area?.id, projectID: $0.todo?.project?.id) }
            + linkedTodos.map { Context(id: $0.id, todoID: nil, areaID: $0.area?.id, projectID: $0.project?.id) }
        self.segments = segments.map {
            Segment(id: $0.id, startedAt: $0.startedAt, endedAt: $0.endedAt,
                    startFocusSeconds: $0.startFocusSeconds, endFocusSeconds: $0.endFocusSeconds,
                    todoID: $0.todo?.id, areaID: $0.area?.id)
        }
    }

    private static func records(_ records: [Record]) -> [Record] {
        Array(Set(records)).sorted { $0.id.uuidString < $1.id.uuidString }
    }

    private struct Record: Hashable {
        let id: UUID
        let updatedAt: Date
    }

    private struct Context: Hashable {
        let id: UUID
        let todoID: UUID?
        let areaID: UUID?
        let projectID: UUID?
    }

    private struct Segment: Hashable {
        let id: UUID
        let startedAt: Date
        let endedAt: Date?
        let startFocusSeconds: Int
        let endFocusSeconds: Int?
        let todoID: UUID?
        let areaID: UUID?
    }
}

/// Only records with a currently rendered, changing end need a presentation deadline.
struct HistoryCalendarRefreshPolicy {
    static func isLiveRest(_ record: FlowBreak) -> Bool {
        !record.isDeleted && record.adjustedEndAt == nil
            && record.connectedUntil == nil && record.timerStoppedAt == nil
    }

    static func needsReferenceDate(breaks: [FlowBreak], interval: DateInterval?) -> Bool {
        breaks.contains { record in
            isLiveRest(record) && interval.map { record.startedAt < $0.end } != false
        }
    }

    static func nextRefresh(
        items: [HistoryCalendarItem],
        visibleKinds: Set<HistoryCalendarItemKind>,
        after referenceDate: Date
    ) -> Date? {
        guard visibleKinds.contains(.rest), items.contains(where: { item in
            guard item.kind == .rest, let record = item.flowBreak else { return false }
            return isLiveRest(record)
        }) else { return nil }
        return Date(timeIntervalSinceReferenceDate:
            (floor(referenceDate.timeIntervalSinceReferenceDate / 60) + 1) * 60)
    }
}

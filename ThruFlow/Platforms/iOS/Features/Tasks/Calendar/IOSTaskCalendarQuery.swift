#if os(iOS)
import SwiftData
import SwiftUI

struct IOSTaskCalendarRecords {
    let todos: [Todo]
    let areas: [Area]
    let projects: [Project]
    let snapshot: TaskCalendarSnapshot
    let revision: IOSTaskCalendarRevision
}

struct IOSTaskCalendarRevision: Hashable {
    struct Record: Hashable {
        let id: UUID
        let updatedAt: Date
    }

    let records: [[Record]]
    let calendar: Calendar
    let dayBoundaryHour: Int
    let logicalDay: Date
    let persistenceRevision: Int
}

struct IOSTaskCalendarQuery: View {
    @Environment(\.calendar) private var calendar
    @Environment(\.appDayBoundary) private var dayBoundary
    @Query(sort: \Todo.sortIndex) private var todos: [Todo]
    @Query(sort: \Area.sortIndex) private var areas: [Area]
    @Query(sort: \Project.createdAt) private var projects: [Project]

    let now: Date
    let persistenceRevision: Int
    let cachedRecords: IOSTaskCalendarRecords?
    let onUpdate: (Result<IOSTaskCalendarRecords, Error>) -> Void

    var body: some View {
        let revisions = [
            todos.map { IOSTaskCalendarRevision.Record(id: $0.id, updatedAt: $0.updatedAt) },
            areas.map { IOSTaskCalendarRevision.Record(id: $0.id, updatedAt: $0.updatedAt) },
            projects.map { IOSTaskCalendarRevision.Record(id: $0.id, updatedAt: $0.updatedAt) }
        ]
        let revision = IOSTaskCalendarRevision(
            records: revisions, calendar: calendar,
            dayBoundaryHour: dayBoundary.hour, logicalDay: dayBoundary.day(containing: now, calendar: calendar),
            persistenceRevision: persistenceRevision
        )
        let error = _todos.fetchError ?? _areas.fetchError ?? _projects.fetchError
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: QueryRevision(
                revision: revision,
                failed: error != nil
            )) {
                guard !Task.isCancelled else { return }
                if let error {
                    onUpdate(.failure(error))
                    return
                }
                if let cachedRecords, cachedRecords.revision == revision {
                    onUpdate(.success(cachedRecords))
                    return
                }
                let snapshot = TaskCalendarSnapshot(todos: todos, calendar: calendar, dayBoundary: dayBoundary, now: now)
                onUpdate(.success(IOSTaskCalendarRecords(todos: todos, areas: areas, projects: projects,
                                                       snapshot: snapshot, revision: revision)))
            }
    }

    private struct QueryRevision: Hashable {
        let revision: IOSTaskCalendarRevision
        let failed: Bool
    }
}
#endif

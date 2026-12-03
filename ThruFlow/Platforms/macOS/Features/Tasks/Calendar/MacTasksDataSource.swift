#if os(macOS)
import SwiftData
import SwiftUI

struct MacTasksData {
    let areas: [Area]
    let todos: [Todo]
    let suggestionHistory: MacTaskSuggestionHistory
    let projects: [Project]
    let snapshot: TaskCalendarSnapshot
    let revision: MacTasksDataRevision

    /// Returns no replacement when a visible query validates the retained input.
    static func prepare(
        areas: [Area], todos: [Todo], projects: [Project],
        revision: MacTasksDataRevision, retainedData: MacTasksData?, now: Date
    ) -> Self? {
        guard retainedData?.revision != revision else { return nil }
        let history: MacTaskSuggestionHistory
        if let retainedData, retainedData.revision.todos == revision.todos {
            history = retainedData.suggestionHistory
        } else {
            history = MacTaskSuggestionHistory(todos: todos, versions: revision.todos)
        }
        return Self(
            areas: areas, todos: todos, suggestionHistory: history, projects: projects,
            snapshot: TaskCalendarSnapshot(todos: todos, calendar: revision.calendar,
                                           dayBoundary: revision.dayBoundary, now: now),
            revision: revision
        )
    }
}

/// The composer first asks for history when focused. Sort the captured dates
/// once, without reading SwiftData properties in the comparison loop.
@MainActor
final class MacTaskSuggestionHistory {
    static let empty = MacTaskSuggestionHistory(todos: [], versions: [])

    private let todos: [Todo]
    private let versions: [MacTaskRecordVersion]

    init(todos: [Todo], versions: [MacTaskRecordVersion]) {
        self.todos = todos
        self.versions = versions
    }

    private(set) lazy var recentTodos: [Todo] = versions.indices
        .sorted { versions[$0].updatedAt > versions[$1].updatedAt }
        .map { todos[$0] }
}

struct MacTasksDataSource: View {
    @Environment(\.calendar) private var calendar
    @Environment(\.appDayBoundary) private var dayBoundary
    @Query(sort: \Area.name) private var areas: [Area]
    @Query(sort: \Todo.sortIndex) private var todos: [Todo]
    @Query(sort: \Project.createdAt) private var projects: [Project]

    let now: Date
    let persistenceRevision: Int
    let retainedData: MacTasksData?
    let onUpdate: (Result<MacTasksData, Error>) -> Void

    var body: some View {
        let revision = MacTasksDataRevision(
            areas: areas.map { MacTaskRecordVersion(id: $0.id, updatedAt: $0.updatedAt) },
            todos: todos.map { MacTaskRecordVersion(id: $0.id, updatedAt: $0.updatedAt) },
            projects: projects.map { MacTaskRecordVersion(id: $0.id, updatedAt: $0.updatedAt) },
            calendar: calendar,
            dayBoundary: dayBoundary,
            logicalDay: dayBoundary.day(containing: now, calendar: calendar),
            persistenceRevision: persistenceRevision,
            failed: loadError != nil
        )

        Color.clear
            .onChange(of: revision, initial: true) { _, _ in
                if let loadError {
                    onUpdate(.failure(loadError))
                    return
                }
                if let prepared = MacTasksData.prepare(
                    areas: areas, todos: todos, projects: projects, revision: revision,
                    retainedData: retainedData, now: now
                ) {
                    onUpdate(.success(prepared))
                } else if let retainedData {
                    onUpdate(.success(retainedData))
                }
            }
    }

    private var loadError: Error? {
        _areas.fetchError ?? _todos.fetchError ?? _projects.fetchError
    }
}

struct MacTaskRecordVersion: Hashable {
    let id: UUID
    let updatedAt: Date
}

struct MacTasksDataRevision: Hashable {
    let areas: [MacTaskRecordVersion]
    let todos: [MacTaskRecordVersion]
    let projects: [MacTaskRecordVersion]
    let calendar: Calendar
    let dayBoundary: AppDayBoundary
    let logicalDay: Date
    let persistenceRevision: Int
    let failed: Bool
}
#endif

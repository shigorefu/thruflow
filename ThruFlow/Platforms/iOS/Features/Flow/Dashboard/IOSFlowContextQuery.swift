#if os(iOS)
import SwiftData
import SwiftUI

/// Mounted only while Flow is active; query windows are renewed each logical day.
struct IOSFlowContextQuery: View {
    @Query(sort: \Area.updatedAt, order: .reverse) private var areas: [Area]
    @Query(sort: \Project.createdAt) private var projects: [Project]
    @Query private var todos: [Todo]
    let onUpdate: ([Area], [Project], [Todo]) -> Void

    init(date: Date, calendar: Calendar, onUpdate: @escaping ([Area], [Project], [Todo]) -> Void) {
        let cutoff = calendar.date(byAdding: .day, value: -16, to: date) ?? .distantPast
        let upperBound = calendar.date(byAdding: .day, value: 2, to: date) ?? .distantFuture
        let missingDate = Date.distantPast
        _todos = Query(filter: #Predicate<Todo> {
            ($0.scheduledDate ?? missingDate) >= cutoff && ($0.scheduledDate ?? missingDate) < upperBound
        }, sort: \Todo.updatedAt, order: .reverse)
        self.onUpdate = onUpdate
    }

    var body: some View {
        let revision = Revision(
            areas: areas.map { Record(id: $0.id, updatedAt: $0.updatedAt, areaUpdatedAt: nil) },
            projects: projects.map { Record(id: $0.id, updatedAt: $0.updatedAt, areaUpdatedAt: $0.area?.updatedAt) },
            todos: todos.map { Record(id: $0.id, updatedAt: $0.updatedAt, areaUpdatedAt: $0.area?.updatedAt) }
        )
        Color.clear.allowsHitTesting(false).accessibilityHidden(true)
            .task(id: revision) {
                guard !Task.isCancelled else { return }
                onUpdate(areas, projects, todos)
            }
    }

    private struct Record: Hashable {
        let id: UUID
        let updatedAt: Date
        let areaUpdatedAt: Date?
    }
    private struct Revision: Hashable {
        let areas: [Record]
        let projects: [Record]
        let todos: [Record]
    }
}
#endif

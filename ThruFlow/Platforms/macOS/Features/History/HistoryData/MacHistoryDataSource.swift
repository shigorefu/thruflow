#if os(macOS)
import Combine
import CoreData
import SwiftData
import SwiftUI

struct MacHistoryRequest: Hashable {
    let period: DateInterval?
    let miniCalendar: DateInterval?
    let calendar: Calendar

    var sessionInterval: DateInterval? {
        guard let period else { return nil }
        guard let miniCalendar else { return period }
        return DateInterval(start: min(period.start, miniCalendar.start), end: max(period.end, miniCalendar.end))
    }
}

struct MacHistoryCacheEntry {
    let request: MacHistoryRequest
    let data: MacHistoryData
}

struct MacHistoryData {
    let sessions: [FlowSession]
    let breaks: [FlowBreak]
    let todos: [Todo]
    let areas: [Area]
    let revision: HistoryDataRevision
}

struct MacHistoryDataSource: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var sessions: [FlowSession]
    @Query private var breaks: [FlowBreak]
    @Query private var todos: [Todo]
    @Query(sort: \Area.sortIndex) private var areas: [Area]

    @State private var persistenceRevision = 0

    let request: MacHistoryRequest
    let onUpdate: (Result<MacHistoryData, Error>) -> Void

    init(request: MacHistoryRequest, onUpdate: @escaping (Result<MacHistoryData, Error>) -> Void) {
        self.request = request
        self.onUpdate = onUpdate
        let periodQueries = HistoryPresentationQueries(interval: request.period, calendar: request.calendar)
        let sessionQueries = HistoryPresentationQueries(interval: request.sessionInterval, calendar: request.calendar)
        _sessions = Query(sessionQueries.sessions)
        _breaks = Query(periodQueries.breaks)
        _todos = Query(periodQueries.todos)
    }

    var body: some View {
        let revision = Revision(
            data: HistoryDataRevision(sessions: sessions, breaks: breaks, todos: todos),
            areas: areas.map { RecordVersion(id: $0.id, updatedAt: $0.updatedAt) },
            persistenceRevision: persistenceRevision,
            failed: loadError != nil
        )

        Color.clear
            .task(id: revision) {
                guard !Task.isCancelled else { return }
                onUpdate(Result { try readData() })
            }
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)
                .merge(with: NotificationCenter.default.publisher(for: .NSPersistentStoreRemoteChange))
                .receive(on: RunLoop.main)) { notification in
                    guard PersistenceChangeScope.affects(notification, entities: ["FlowSession", "FlowBreak", "FlowSegment", "Todo", "Direction", "Project"]) else { return }
                    persistenceRevision &+= 1
            }
    }

    private var loadError: Error? {
        _sessions.fetchError ?? _breaks.fetchError ?? _todos.fetchError ?? _areas.fetchError
    }

    private func readData() throws -> MacHistoryData {
        if let loadError { throw loadError }

        let loadedSessionIDs = Set(sessions.map(\.id))
        let missingSessionIDs = Set(breaks.map(\.previousSessionID)).subtracting(loadedSessionIDs)
        let relatedSessions = missingSessionIDs.isEmpty
            ? []
            : try modelContext.fetch(HistoryPresentationQueries.relatedSessions(for: Array(missingSessionIDs)))

        let loadedSessions = sessions + relatedSessions
        let loadedTodos = HistoryPresentationQueries.includingLinkedTodos(todos, from: sessions, interval: request.period)
        return MacHistoryData(
            sessions: loadedSessions,
            breaks: breaks,
            todos: loadedTodos,
            areas: areas,
            revision: HistoryDataRevision(sessions: loadedSessions, breaks: breaks, todos: loadedTodos)
        )
    }

    private struct RecordVersion: Hashable {
        let id: UUID
        let updatedAt: Date
    }

    private struct Revision: Hashable {
        let data: HistoryDataRevision
        let areas: [RecordVersion]
        let persistenceRevision: Int
        let failed: Bool
    }
}
#endif

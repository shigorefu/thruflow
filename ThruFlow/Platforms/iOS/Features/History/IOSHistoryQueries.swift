#if os(iOS)
import Combine
import CoreData
import SwiftData
import SwiftUI

struct IOSHistoryRequest: Hashable {
    let interval: DateInterval?
    let calendar: Calendar
}

struct IOSHistoryRecords {
    let request: IOSHistoryRequest
    let sessions: [FlowSession]
    let breaks: [FlowBreak]
    let todos: [Todo]
    let revision: HistoryDataRevision
}

struct IOSHistoryIndicatorWindow {
    let interval: DateInterval
    let range: HistoryCalendarRange
    let calendar: Calendar
}

struct IOSHistoryIndicators {
    let request: IOSHistoryRequest
    let visibleAreaTypes: Set<AreaType>?
    let colors: IOSHistoryActivityColorIndex
}

struct IOSHistoryRecordsQuery: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var sessions: [FlowSession]
    @Query private var breaks: [FlowBreak]
    @Query private var todos: [Todo]

    @State private var persistenceRevision = 0

    let request: IOSHistoryRequest
    let onUpdate: (Result<IOSHistoryRecords, Error>) -> Void

    init(request: IOSHistoryRequest, onUpdate: @escaping (Result<IOSHistoryRecords, Error>) -> Void) {
        self.request = request
        self.onUpdate = onUpdate
        let queries = HistoryPresentationQueries(interval: request.interval, calendar: request.calendar)
        _sessions = Query(queries.sessions)
        _breaks = Query(queries.breaks)
        _todos = Query(queries.todos)
    }

    var body: some View {
        let revision = HistoryDataRevision(sessions: sessions, breaks: breaks, todos: todos)
        let error = _sessions.fetchError ?? _breaks.fetchError ?? _todos.fetchError
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: Revision(records: revision, persistenceRevision: persistenceRevision, failed: error != nil)) {
                guard !Task.isCancelled else { return }
                do {
                    if let error { throw error }
                    let sessionIDs = Set(sessions.map(\.id))
                    let relatedIDs = Set(breaks.map(\.previousSessionID)).subtracting(sessionIDs)
                    let relatedSessions = relatedIDs.isEmpty ? [] : try modelContext.fetch(
                        HistoryPresentationQueries.relatedSessions(for: Array(relatedIDs))
                    )
                    let loadedSessions = sessions + relatedSessions
                    let loadedTodos = HistoryPresentationQueries.includingLinkedTodos(todos, from: sessions, interval: request.interval)
                    guard !Task.isCancelled else { return }
                    onUpdate(.success(IOSHistoryRecords(
                        request: request,
                        sessions: loadedSessions,
                        breaks: breaks,
                        todos: loadedTodos,
                        revision: HistoryDataRevision(sessions: loadedSessions, breaks: breaks, todos: loadedTodos)
                    )))
                } catch {
                    onUpdate(.failure(error))
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)
                .merge(with: NotificationCenter.default.publisher(for: .NSPersistentStoreRemoteChange))
                .receive(on: RunLoop.main)) { notification in
                    guard PersistenceChangeScope.affects(notification, entities: ["FlowSession", "FlowBreak", "FlowSegment", "Todo", "Direction", "Project"]) else { return }
                    persistenceRevision &+= 1
            }
    }

    private struct Revision: Hashable {
        let records: HistoryDataRevision
        let persistenceRevision: Int
        let failed: Bool
    }
}

struct IOSHistoryIndicatorQuery: View {
    @Query private var sessions: [FlowSession]
    let request: IOSHistoryRequest
    let visibleAreaTypes: Set<AreaType>?
    let onUpdate: (IOSHistoryActivityColorIndex) -> Void

    init(request: IOSHistoryRequest, visibleAreaTypes: Set<AreaType>?, onUpdate: @escaping (IOSHistoryActivityColorIndex) -> Void) {
        _sessions = Query(HistoryPresentationQueries(interval: request.interval, calendar: request.calendar).sessions)
        self.request = request
        self.visibleAreaTypes = visibleAreaTypes
        self.onUpdate = onUpdate
    }

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: Revision(data: HistoryDataRevision(sessions: sessions, breaks: [], todos: []), visibleAreaTypes: visibleAreaTypes)) {
                guard !Task.isCancelled else { return }
                onUpdate(IOSHistoryActivityColorIndex(sessions: sessions, visibleAreaTypes: visibleAreaTypes, calendar: request.calendar))
            }
    }

    private struct Revision: Hashable {
        let data: HistoryDataRevision
        let visibleAreaTypes: Set<AreaType>?
    }
}

struct IOSHistoryPresentationKey: Hashable {
    let input: HistoryReportInput
    let revision: HistoryDataRevision
    let referenceDate: Date?
    let includesCalendar: Bool
    let includesAggregates: Bool

    func matchesContent(of other: Self) -> Bool {
        input == other.input && revision == other.revision
            && includesCalendar == other.includesCalendar && includesAggregates == other.includesAggregates
    }
}

struct IOSHistoryPresentation {
    let key: IOSHistoryPresentationKey
    let report: HistoryPeriodReport?
    let calendarItems: [HistoryCalendarItem]
}

/// Scoped to visible History; display-only filter and editor changes reuse its result.
struct IOSHistoryProjection: View {
    let key: IOSHistoryPresentationKey
    let records: IOSHistoryRecords
    let onUpdate: (IOSHistoryPresentation) -> Void

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: key) {
                await Task.yield()
                guard !Task.isCancelled else { return }
                let report = key.includesAggregates
                    ? HistoryPeriodReport(input: key.input, sessions: records.sessions, todos: records.todos)
                    : nil
                let items: [HistoryCalendarItem]
                if !key.includesCalendar {
                    items = []
                } else if key.input.isSearching {
                    items = DatabaseSearchBuilder(calendar: key.input.calendar).historyCalendarItems(
                        query: key.input.searchText, sessions: records.sessions, breaks: records.breaks,
                        referenceDate: key.referenceDate ?? .now
                    )
                } else {
                    items = HistoryCalendarBuilder(calendar: key.input.calendar).build(
                        interval: key.input.interval, sessions: records.sessions, breaks: records.breaks,
                        referenceDate: key.referenceDate ?? .now
                    ).items
                }
                guard !Task.isCancelled else { return }
                onUpdate(IOSHistoryPresentation(key: key, report: report, calendarItems: items))
            }
    }
}
#endif

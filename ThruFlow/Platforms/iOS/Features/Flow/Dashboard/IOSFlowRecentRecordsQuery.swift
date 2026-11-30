#if os(iOS)
import SwiftData
import SwiftUI

struct IOSFlowRecentRecords {
    let sessions: [FlowSession]
    let breaks: [FlowBreak]
    let revision: IOSFlowRecentRecordsRevision
}

struct IOSFlowRecentRecordsRevision: Hashable {
    struct Record: Hashable {
        let id: UUID
        let updatedAt: Date
    }
    let sessions: [Record]
    let breaks: [Record]
}

struct IOSFlowRecentRecordsQuery: View {
    @Query private var sessions: [FlowSession]
    @Query private var breaks: [FlowBreak]

    let onUpdate: (IOSFlowRecentRecords) -> Void

    init(date: Date, calendar: Calendar, onUpdate: @escaping (IOSFlowRecentRecords) -> Void) {
        let cutoff = calendar.date(byAdding: .day, value: -16, to: date) ?? .distantPast
        _sessions = Query(
            filter: #Predicate<FlowSession> { $0.startedAt >= cutoff },
            sort: \FlowSession.updatedAt,
            order: .reverse
        )
        _breaks = Query(
            filter: #Predicate<FlowBreak> { $0.startedAt >= cutoff },
            sort: \FlowBreak.updatedAt,
            order: .reverse
        )
        self.onUpdate = onUpdate
    }

    var body: some View {
        let revision = IOSFlowRecentRecordsRevision(
            sessions: sessions.map { .init(id: $0.id, updatedAt: $0.updatedAt) },
            breaks: breaks.map { .init(id: $0.id, updatedAt: $0.updatedAt) }
        )
        Color.clear
            .allowsHitTesting(false)
            .task(id: revision) {
                guard !Task.isCancelled else { return }
                onUpdate(IOSFlowRecentRecords(sessions: sessions, breaks: breaks, revision: revision))
            }
    }
}
#endif

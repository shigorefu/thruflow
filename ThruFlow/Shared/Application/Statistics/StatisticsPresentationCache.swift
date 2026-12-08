import Foundation
import Observation

struct StatisticsReportKey: Hashable {
    let filter: StatisticsPeriodFilter
    let calendar: Calendar
    let dayBoundary: AppDayBoundary
    let logicalDay: Date
    let persistenceRevision: Int
}

/// One window owns the last four report presentations, including cards that
/// completed before the user left. Active reads remain owned by the visible view.
@MainActor @Observable
final class StatisticsPresentationCache {
    private struct Entry {
        let key: StatisticsReportKey
        var cards = StatisticsPresentationCards()
        var snapshot: StatisticsPeriodSnapshot?
    }

    private var entries: [Entry] = []
    private(set) var persistenceRevision = 0

    func recordChange(_ notification: Notification) {
        guard PersistenceChangeScope.affects(notification, entities: [
            "FlowSession", "FlowSegment", "FlowBreak", "Todo", "Direction", "Project"
        ]) else { return }
        persistenceRevision &+= 1
    }

    func cards(for key: StatisticsReportKey) -> StatisticsPresentationCards? {
        entries.first { $0.key == key }?.cards
    }

    func snapshot(for key: StatisticsReportKey) -> StatisticsPeriodSnapshot? {
        entries.first { $0.key == key }?.snapshot
    }

    func missing(_ demanded: Set<StatisticsCardKind>, for key: StatisticsReportKey) -> Set<StatisticsCardKind> {
        guard let prepared = cards(for: key) else { return demanded }
        return demanded.filter { prepared[$0] == nil }
    }

    func apply(_ update: StatisticsPresentationUpdate, for key: StatisticsReportKey) {
        guard key.persistenceRevision == persistenceRevision else { return }
        var entry = entries.first { $0.key == key } ?? Entry(key: key)
        entry.cards.apply(update)
        if case .report(let snapshot) = update { entry.snapshot = snapshot }
        entries.removeAll { $0.key.filter == key.filter }
        entries.insert(entry, at: 0)
        if entries.count > 4 { entries.removeLast() }
    }
}

#if os(macOS)
import SwiftUI

struct MacHistoryProjectionKey: Hashable {
    let input: HistoryReportInput
    let revision: HistoryDataRevision
    let referenceDate: Date?
    let includesCalendar: Bool
    let includesAggregates: Bool
    let includesWeeklySections: Bool

    func matchesContent(of other: Self) -> Bool {
        input == other.input && revision == other.revision
            && includesCalendar == other.includesCalendar && includesAggregates == other.includesAggregates
            && includesWeeklySections == other.includesWeeklySections
    }
}

struct MacHistoryProjectionResult {
    let key: MacHistoryProjectionKey
    let report: HistoryPeriodReport?
    let calendarItems: [HistoryCalendarItem]
    let weeklySections: [HistoryTaskDaySection]
}

struct MacHistoryProjection: View {
    let key: MacHistoryProjectionKey
    let data: MacHistoryData
    var retainedReport: HistoryPeriodReport? = nil
    let onUpdate: (MacHistoryProjectionResult) -> Void

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: key) {
                await Task.yield()
                guard !Task.isCancelled else { return }
                let report = key.includesAggregates
                    ? (retainedReport ?? HistoryPeriodReport(input: key.input, sessions: data.sessions, todos: data.todos))
                    : nil
                let items: [HistoryCalendarItem]
                if !key.includesCalendar {
                    items = []
                } else if key.input.isSearching {
                    items = DatabaseSearchBuilder(calendar: key.input.calendar).historyCalendarItems(
                        query: key.input.searchText, sessions: data.sessions, breaks: data.breaks,
                        referenceDate: key.referenceDate ?? .now
                    )
                } else {
                    items = HistoryCalendarBuilder(calendar: key.input.calendar).build(
                        interval: key.input.interval, sessions: data.sessions, breaks: data.breaks,
                        referenceDate: key.referenceDate ?? .now
                    ).items
                }
                let sections: [HistoryTaskDaySection] = key.includesWeeklySections ? (0..<7).compactMap { offset in
                    guard let date = key.input.calendar.date(byAdding: .day, value: offset, to: key.input.interval.start) else { return nil }
                    let snapshot = DayHistoryBuilder(calendar: key.input.calendar, dayBoundary: AppDayBoundary(hour: key.input.dayBoundaryHour))
                        .build(date: date, sessions: data.sessions, todos: data.todos)
                    let tasks = snapshot.taskSummaries
                    guard !tasks.isEmpty else { return nil }
                    return HistoryTaskDaySection(date: date, snapshot: snapshot, tasks: tasks)
                } : []
                guard !Task.isCancelled else { return }
                onUpdate(MacHistoryProjectionResult(key: key, report: report, calendarItems: items, weeklySections: sections))
            }
    }
}
#endif

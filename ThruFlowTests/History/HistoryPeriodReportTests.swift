import Foundation
import Testing
@testable import ThruFlow

@MainActor
struct HistoryPeriodReportTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    @Test func periodSummaryAndBreakdownsUseTheSameExactInterval() {
        let area = Area(name: "Work", type: .neutral)
        let todo = Todo(title: "Review", area: area)
        let start = Date(timeIntervalSince1970: 86_400)
        let included = session(area: area, todo: todo, start: start.addingTimeInterval(60))
        let excluded = session(area: area, todo: todo, start: start.addingTimeInterval(-3_600))
        let input = HistoryReportInput(interval: DateInterval(start: start, duration: 3_600), calendar: calendar,
                                       dayBoundaryHour: 4, searchText: "")

        let report = HistoryPeriodReport(input: input, sessions: [included, excluded], todos: [todo])

        #expect(report.snapshot.interval == input.interval)
        #expect(report.snapshot.flowCount == 1)
        #expect(report.snapshot.totalFocusSeconds == 1_500)
        #expect(report.taskSummaries.reduce(0) { $0 + $1.focusSeconds } == report.snapshot.totalFocusSeconds)
        #expect(report.areaSummaries.reduce(0) { $0 + $1.focusSeconds } == report.snapshot.totalFocusSeconds)
        #expect(report.tasksByArea[area.id]?.first?.todoID == todo.id)
    }

    @Test func explicitSearchKeepsAllHistoryScopeForBothBreakdowns() {
        let area = Area(name: "Work", type: .neutral)
        let todo = Todo(title: "Review", area: area)
        let start = Date(timeIntervalSince1970: 86_400)
        let prior = session(area: area, todo: todo, start: start.addingTimeInterval(-3_600))
        let input = HistoryReportInput(interval: DateInterval(start: start, duration: 3_600), calendar: calendar,
                                       dayBoundaryHour: 4, searchText: "Review")

        let report = HistoryPeriodReport(input: input, sessions: [prior], todos: [todo])

        #expect(report.snapshot.flowCount == 1)
        #expect(report.taskSummaries.first?.focusSeconds == 1_500)
        #expect(report.areaSummaries.first?.focusSeconds == 1_500)
    }

    @Test func historyUsesProjectContextWithoutSplittingAreaTotals() throws {
        let area = Area(name: "Work", type: .neutral)
        let todo = Todo(title: "Review", area: area)
        let project = Project(name: "Release", area: area)
        todo.project = project
        let start = Date(timeIntervalSince1970: 86_400)
        let record = session(area: area, todo: todo, start: start)
        let interval = DateInterval(start: start, duration: 3_600)
        let report = DayHistoryBuilder(calendar: calendar).build(interval: interval, sessions: [record], todos: [todo])
        let item = try #require(HistoryCalendarBuilder(calendar: calendar)
            .build(interval: interval, sessions: [record], breaks: []).items.first)
        #expect(item.subtitle == "Work/Release")
        #expect(report.taskSummaries.first?.areaName == "Work/Release")
        #expect(report.areaSummaries.first?.name == "Work")
        let snapshot = item.presentationSnapshot()
        project.name = "Review"
        #expect(item.displaySubtitle == "Work/Review")
        todo.project = nil
        #expect(item.displaySubtitle == "Work")
        #expect(snapshot.displaySubtitle == "Work/Release")
    }

    @Test func linkedEntityEditsInvalidateWithoutChangingSessionTimestamp() {
        let area = Area(name: "Work", type: .neutral)
        let todo = Todo(title: "Review", area: area)
        let project = Project(name: "Release", area: area)
        todo.project = project
        let record = session(area: area, todo: todo, start: Date(timeIntervalSince1970: 86_400))
        let sessionUpdatedAt = record.updatedAt
        func revision() -> HistoryDataRevision { HistoryDataRevision(sessions: [record], breaks: [], todos: []) }
        let original = revision()
        todo.title = "Final review"
        todo.updatedAt = todo.updatedAt.addingTimeInterval(1)
        let renamedTask = revision()
        area.colorHex = "#123456"
        area.updatedAt = area.updatedAt.addingTimeInterval(1)
        let recoloredArea = revision()
        project.name = "Version 2"
        project.updatedAt = project.updatedAt.addingTimeInterval(1)

        #expect(original != renamedTask)
        #expect(renamedTask != recoloredArea)
        #expect(recoloredArea != revision())
        #expect(record.updatedAt == sessionUpdatedAt)
    }

    @Test func segmentValuesInvalidateWithoutAParentTimestamp() {
        let area = Area(name: "Work", type: .neutral)
        let todo = Todo(title: "Review", area: area)
        let record = session(area: area, todo: todo, start: Date(timeIntervalSince1970: 86_400))
        let segment = FlowSegment(session: record, area: area, todo: todo, startedAt: record.startedAt, startFocusSeconds: 0)
        segment.close(at: record.startedAt.addingTimeInterval(1_500), totalFocusSeconds: 1_500)
        record.segments = [segment]
        let original = HistoryDataRevision(sessions: [record], breaks: [], todos: [])
        let sessionUpdatedAt = record.updatedAt
        segment.endFocusSeconds = 1_200

        #expect(original != HistoryDataRevision(sessions: [record], breaks: [], todos: []))
        #expect(record.updatedAt == sessionUpdatedAt)
    }

    @Test func liveRestKeepsRealEndAndRefreshesOnResumption() throws {
        let start = Date(timeIntervalSince1970: 1_000)
        let rest = liveRest(start: start)
        let interval = DateInterval(start: start.addingTimeInterval(200), duration: 100)
        let initial = start.addingTimeInterval(250)
        let resumed = start.addingTimeInterval(900)
        let builder = HistoryCalendarBuilder(calendar: calendar)
        let initialItems = builder.build(interval: interval, sessions: [], breaks: [rest], referenceDate: initial).items
        let resumedItems = builder.build(interval: interval, sessions: [], breaks: [rest], referenceDate: resumed).items
        let initialItem = try #require(initialItems.first)
        let resumedItem = try #require(resumedItems.first)

        #expect(initialItem.endedAt == initial)
        #expect(resumedItem.endedAt == resumed)
        #expect(resumedItem.endedAt > interval.end)
        #expect(HistoryCalendarRefreshPolicy.nextRefresh(items: initialItems, visibleKinds: [.rest], after: initial) == Date(timeIntervalSince1970: 1_260))
        #expect(HistoryCalendarRefreshPolicy.nextRefresh(items: resumedItems, visibleKinds: [.rest], after: resumed) != nil)
        #expect(HistoryCalendarRefreshPolicy.nextRefresh(items: resumedItems, visibleKinds: [.flow], after: resumed) == nil)
        let nonmatching = resumedItems.filter(DatabaseSearchQuery(text: "unrelated task").matchesHistory)
        #expect(HistoryCalendarRefreshPolicy.nextRefresh(items: nonmatching, visibleKinds: [.rest], after: resumed) == nil)
        #expect(HistoryCalendarRefreshPolicy.nextRefresh(items: initialItems, visibleKinds: [.rest], after: Date(timeIntervalSince1970: 1_260)) == Date(timeIntervalSince1970: 1_320))
    }

    @Test func staticAndUnrelatedRestDoNotScheduleCalendarWork() {
        let start = Date(timeIntervalSince1970: 1_000)
        let rest = liveRest(start: start)
        let interval = DateInterval(start: start.addingTimeInterval(200), duration: 100)
        let reference = start.addingTimeInterval(900)
        let builder = HistoryCalendarBuilder(calendar: calendar)
        rest.timerStoppedAt = start.addingTimeInterval(250)
        let items = builder.build(interval: interval, sessions: [], breaks: [rest], referenceDate: reference).items
        #expect(HistoryCalendarRefreshPolicy.nextRefresh(items: items, visibleKinds: [.rest], after: reference) == nil)
        #expect(!HistoryCalendarRefreshPolicy.needsReferenceDate(breaks: [rest], interval: interval))
        let unrelated = liveRest(start: interval.end.addingTimeInterval(60))
        let unrelatedItems = builder.build(interval: interval, sessions: [], breaks: [unrelated], referenceDate: reference).items
        #expect(unrelatedItems.isEmpty)
        #expect(!HistoryCalendarRefreshPolicy.needsReferenceDate(breaks: [unrelated], interval: interval))
        #expect(HistoryCalendarRefreshPolicy.nextRefresh(items: unrelatedItems, visibleKinds: [.rest], after: reference) == nil)
    }

    @Test func everyResolvedOrDeletedRestHasNoLiveEnd() {
        let rest = liveRest(start: Date(timeIntervalSince1970: 1_000))
        let end = rest.startedAt.addingTimeInterval(300)
        #expect(HistoryCalendarRefreshPolicy.isLiveRest(rest))
        rest.adjustedEndAt = end
        #expect(!HistoryCalendarRefreshPolicy.isLiveRest(rest))
        rest.adjustedEndAt = nil
        rest.connectedUntil = end
        #expect(!HistoryCalendarRefreshPolicy.isLiveRest(rest))
        rest.connectedUntil = nil
        rest.timerStoppedAt = end
        #expect(!HistoryCalendarRefreshPolicy.isLiveRest(rest))
        rest.timerStoppedAt = nil
        rest.deletedAt = end
        #expect(!HistoryCalendarRefreshPolicy.isLiveRest(rest))
    }

    private func liveRest(start: Date) -> FlowBreak {
        FlowBreak(seriesID: UUID(), previousSessionID: UUID(), startedAt: start, plannedDurationSeconds: 300)
    }

    private func session(area: Area, todo: Todo, start: Date) -> FlowSession {
        FlowSession(area: area, todo: todo, mode: .twentyFiveFive, phase: .completed, status: .completed,
                    startedAt: start, plannedEndAt: start.addingTimeInterval(1_500),
                    endedAt: start.addingTimeInterval(1_500), plannedFocusDurationSeconds: 1_500,
                    actualFocusDurationSeconds: 1_500, plannedBreakDurationSeconds: 300)
    }
}

#if os(macOS)
import Foundation
import Testing
@testable import ThruFlow

@MainActor
struct MacTasksPresentationTests {
    @Test func unchangedQueryValidationRequestsNoReplacement() throws {
        let fixture = makeFixture()
        let revision = revision(for: fixture.todos, area: fixture.area, now: fixture.now)
        let prepared = try #require(MacTasksData.prepare(
            areas: [fixture.area], todos: fixture.todos, projects: [],
            revision: revision, retainedData: nil, now: fixture.now
        ))
        #expect(prepared.suggestionHistory.recentTodos.map(\.id) == fixture.todos.reversed().map(\.id))
        for _ in 0..<3 {
            #expect(MacTasksData.prepare(
                areas: [fixture.area], todos: fixture.todos, projects: [],
                revision: revision, retainedData: prepared, now: fixture.now
            ) == nil)
        }
    }

    @Test func logicalDayRefreshesBacklogAndPreservesPreparedSuggestions() throws {
        let fixture = makeFixture()
        let initialRevision = revision(for: fixture.todos, area: fixture.area, now: fixture.now)
        let initial = try #require(MacTasksData.prepare(
            areas: [fixture.area], todos: fixture.todos, projects: [],
            revision: initialRevision, retainedData: nil, now: fixture.now
        ))
        #expect(initial.snapshot.backlog.overdue.isEmpty)
        let nextDay = fixture.now.addingTimeInterval(120)
        let updated = try #require(MacTasksData.prepare(
            areas: [fixture.area], todos: fixture.todos, projects: [],
            revision: revision(for: fixture.todos, area: fixture.area, now: nextDay),
            retainedData: initial, now: nextDay
        ))
        #expect(updated.snapshot.backlog.overdue.map(\.id) == fixture.todos.map(\.id))
        #expect(updated.suggestionHistory === initial.suggestionHistory)
    }

    @Test func recordAndPolicyChangesInvalidateTheRetainedProjection() throws {
        let fixture = makeFixture()
        let initial = try #require(MacTasksData.prepare(
            areas: [fixture.area], todos: fixture.todos, projects: [],
            revision: revision(for: fixture.todos, area: fixture.area, now: fixture.now),
            retainedData: nil, now: fixture.now
        ))
        fixture.todos[0].updatedAt = fixture.now.addingTimeInterval(30)
        let changed = try #require(MacTasksData.prepare(
            areas: [fixture.area], todos: fixture.todos, projects: [],
            revision: revision(for: fixture.todos, area: fixture.area, now: fixture.now),
            retainedData: initial, now: fixture.now
        ))
        #expect(changed.suggestionHistory !== initial.suggestionHistory)
        #expect(changed.suggestionHistory.recentTodos.first?.id == fixture.todos[0].id)
        var alternateCalendar = calendar()
        alternateCalendar.firstWeekday = 2
        for key in [
            revision(for: fixture.todos, area: fixture.area, now: fixture.now, calendar: alternateCalendar),
            revision(for: fixture.todos, area: fixture.area, now: fixture.now, boundary: .midnight),
            revision(for: fixture.todos, area: fixture.area, now: fixture.now, persistenceRevision: 1)
        ] {
            #expect(MacTasksData.prepare(areas: [fixture.area], todos: fixture.todos, projects: [],
                revision: key, retainedData: changed, now: fixture.now) != nil)
        }
    }

    private func makeFixture() -> (area: Area, todos: [Todo], now: Date) {
        let policy = calendar()
        let now = policy.date(from: DateComponents(year: 2026, month: 7, day: 11, hour: 3, minute: 59))!
        let scheduled = policy.date(from: DateComponents(year: 2026, month: 7, day: 10))!
        let area = Area(name: "Work", type: .neutral)
        let first = Todo(title: "First", area: area, scheduledDate: scheduled,
                         updatedAt: now.addingTimeInterval(-20))
        let second = Todo(title: "Second", area: area, scheduledDate: scheduled,
                          sortIndex: 1, updatedAt: now.addingTimeInterval(-10))
        return (area, [first, second], now)
    }

    private func calendar() -> Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        value.firstWeekday = 1
        return value
    }

    private func revision(
        for todos: [Todo], area: Area, now: Date,
        calendar requestedCalendar: Calendar? = nil,
        boundary: AppDayBoundary = AppDayBoundary(hour: 4),
        persistenceRevision: Int = 0
    ) -> MacTasksDataRevision {
        let policy = requestedCalendar ?? calendar()
        return MacTasksDataRevision(
            areas: [MacTaskRecordVersion(id: area.id, updatedAt: area.updatedAt)],
            todos: todos.map { MacTaskRecordVersion(id: $0.id, updatedAt: $0.updatedAt) },
            projects: [], calendar: policy, dayBoundary: boundary,
            logicalDay: boundary.day(containing: now, calendar: policy),
            persistenceRevision: persistenceRevision, failed: false
        )
    }
}
#endif

import Foundation
import SwiftData
import Testing
@testable import ThruFlow

@MainActor
struct FlowDashboardProjectionTests {
    @Test func backgroundReadMatchesSavedSegmentsBreaksAndLiveFocus() async throws {
        let schema = Schema([Area.self, Project.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let container = try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        ])
        let context = container.mainContext
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let day = Date(timeIntervalSince1970: 1_800_057_600)
        let start = calendar.startOfDay(for: day).addingTimeInterval(3600)
        let area = Area(name: "Study", type: .neutral, colorHex: "#34C759")
        let project = Project(name: "Exam", area: area)
        let todo = Todo(title: "", area: area)
        todo.project = project
        context.insert(area)
        context.insert(project)
        context.insert(todo)
        let recorded = FlowSession(area: area, todo: todo, mode: .twentyFiveFive,
            phase: .completed, status: .completed, startedAt: start,
            plannedEndAt: start.addingTimeInterval(1500), endedAt: start.addingTimeInterval(1500),
            plannedFocusDurationSeconds: 1500, actualFocusDurationSeconds: 1500,
            plannedBreakDurationSeconds: 300)
        let live = FlowSession(area: area, todo: todo, mode: .twentyFiveFive,
            startedAt: start.addingTimeInterval(1800), plannedEndAt: start.addingTimeInterval(3300),
            plannedFocusDurationSeconds: 1500, plannedBreakDurationSeconds: 300)
        let segment = FlowSegment(session: live, area: area, todo: todo,
            startedAt: live.startedAt, startFocusSeconds: 0)
        live.resolvedSegments = [segment]
        let rest = FlowBreak(seriesID: recorded.id, previousSessionID: recorded.id,
            startedAt: start.addingTimeInterval(1500), timerStoppedAt: start.addingTimeInterval(1800),
            plannedDurationSeconds: 300)
        let interrupted = FlowSession(area: area, mode: .twentyFiveFive,
            phase: .completed, status: .interrupted, startedAt: start,
            plannedEndAt: start.addingTimeInterval(1500), endedAt: start.addingTimeInterval(1500),
            plannedFocusDurationSeconds: 1500, actualFocusDurationSeconds: 1500,
            plannedBreakDurationSeconds: 300)
        for session in [recorded, live, interrupted] { context.insert(session) }
        context.insert(segment)
        context.insert(rest)
        try context.save()
        let now = live.startedAt.addingTimeInterval(120)
        let input = try await FlowDashboardProjectionActor.loadInput(
            modelContainer: container, date: now, calendar: calendar, dayBoundary: .midnight)
        let value = await FlowDashboardProjectionActor.project(input: input, date: now,
            calendar: calendar, dayBoundary: .midnight, activeSessionID: live.id,
            activeFocusSeconds: 120, visualIdentityID: area.id)
        let snapshot = try #require(value.materialize(sessions: [recorded, live, interrupted], breaks: [rest]))
        let synchronous = FlowDashboardBuilder(calendar: calendar).build(date: now,
            sessions: [recorded, live, interrupted], breaks: [rest], activeSessionID: live.id,
            activeFocusSeconds: 120, visualIdentityID: area.id)
        #expect(snapshot.totalFocusSeconds == 1620)
        #expect(snapshot.totalFocusSeconds == synchronous.totalFocusSeconds)
        #expect(snapshot.flowCount == 2)
        #expect(snapshot.palette == synchronous.palette)
        #expect(snapshot.paletteWeights == synchronous.paletteWeights)
        #expect(snapshot.dailyVisualSeed == synchronous.dailyVisualSeed)
        #expect(snapshot.segments.map(\.id) == synchronous.segments.map(\.id))
        #expect(snapshot.segments.allSatisfy { $0.taskTitle == TodoDisplay.title(for: todo) })
        #expect(snapshot.breaks.count == 1)
        #expect(snapshot.breaks.first?.durationSeconds == 300)
        #expect(value.materialize(sessions: [live], breaks: [rest]) == nil)

        // Repeated live projection uses immutable captured data, never UI-owned models.
        recorded.actualFocusDurationSeconds = 50
        todo.title = "Changed after capture"
        let later = await FlowDashboardProjectionActor.project(input: input,
            date: now.addingTimeInterval(5), calendar: calendar, dayBoundary: .midnight,
            activeSessionID: live.id, activeFocusSeconds: 125, visualIdentityID: area.id)
        #expect(later.totalFocusSeconds == 1625)
        #expect(later.segments.allSatisfy { $0.taskTitle != todo.title })
    }

    @Test func emptyDayAndAppDayBoundaryExcludeEarlierRecords() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let area = Area(name: "Study", type: .neutral)
        let old = FlowSession(area: area, mode: .twentyFiveFive, phase: .completed,
            status: .completed, startedAt: now.addingTimeInterval(-172800),
            plannedEndAt: now.addingTimeInterval(-171300), plannedFocusDurationSeconds: 1500,
            actualFocusDurationSeconds: 1500, plannedBreakDurationSeconds: 300)
        let input = FlowDashboardProjectionActor.capture(sessions: [old], breaks: [])
        let value = await FlowDashboardProjectionActor.project(input: input, date: now,
            calendar: calendar, dayBoundary: AppDayBoundary(hour: 4), activeSessionID: nil,
            activeFocusSeconds: 0, visualIdentityID: nil)
        #expect(value.totalFocusSeconds == 0)
        #expect(value.segments.isEmpty)
        #expect(value.breaks.isEmpty)
        #expect(value.date == AppDayBoundary(hour: 4).day(containing: now, calendar: calendar))
    }
}

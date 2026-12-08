#if os(macOS)
import Combine
import CoreData
import SwiftData
import SwiftUI

struct FlowDashboardData: View {
    @Environment(\.calendar) private var calendar
    @Environment(\.appDayBoundary) private var dayBoundary
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var activeFlowStore: ActiveFlowStore

    @Query private var todos: [Todo]
    @Query private var sessions: [FlowSession]
    @Query private var flowBreaks: [FlowBreak]
    @Query(sort: \Project.createdAt) private var projects: [Project]
    @State private var dayRevision = 0
    @State private var persistenceRevision = 0
    @State private var taskRevision = 0
    let areas: [Area]
    let cards: MacFlowDashboardCards

    init(areas: [Area], cards: MacFlowDashboardCards) {
        let cutoff = Calendar.current.date(byAdding: .day, value: -16, to: .now) ?? .distantPast
        let todoUpperBound = Calendar.current.date(byAdding: .day, value: 2, to: .now) ?? .distantFuture
        let missingScheduledDate = Date.distantPast
        self.areas = areas
        self.cards = cards
        _todos = Query(
            filter: #Predicate<Todo> { todo in
                (todo.scheduledDate ?? missingScheduledDate) >= cutoff &&
                    (todo.scheduledDate ?? missingScheduledDate) < todoUpperBound
            },
            sort: \Todo.updatedAt,
            order: .reverse
        )
        _sessions = Query(
            filter: #Predicate<FlowSession> { $0.startedAt >= cutoff },
            sort: \FlowSession.updatedAt,
            order: .reverse
        )
        _flowBreaks = Query(
            filter: #Predicate<FlowBreak> { $0.startedAt >= cutoff },
            sort: \FlowBreak.updatedAt,
            order: .reverse
        )
    }

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                dayRevision &+= 1
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSSystemClockDidChange)
                .merge(with: NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange))) { _ in
                dayRevision &+= 1
            }
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)
                .merge(with: NotificationCenter.default.publisher(for: .NSPersistentStoreRemoteChange))
                .map { notification in
                    (notification, FlowModeOnlySaveScope.shared.contains(notification))
                }
                .receive(on: RunLoop.main)) { notification, isModeOnlySave in
                guard !isModeOnlySave else { return }
                guard PersistenceChangeScope.affects(notification, entities: [
                    "FlowSession", "FlowSegment", "FlowBreak", "Todo", "Direction", "Project"
                ]) else { return }
                persistenceRevision &+= 1
                if PersistenceChangeScope.affects(notification, entities: ["Todo", "Direction", "Project"]) {
                    taskRevision &+= 1
                }
            }
            .task(id: FlowDashboardDayScheduleID(calendar: calendar, boundary: dayBoundary.hour, revision: dayRevision)) {
                do {
                    let nextDay = AppRefreshSchedule.nextLogicalDay(after: .now, calendar: calendar, dayBoundary: dayBoundary)
                    try await Task.sleep(for: .seconds(max(0, nextDay.timeIntervalSinceNow)))
                    guard !Task.isCancelled else { return }
                    dayRevision &+= 1
                } catch { }
            }
            .task(id: habitPreparationID) {
                await prepareTodayHabits()
            }
            .task(id: snapshotRefreshID) {
                await refreshDashboardCache()
            }
            .task(id: todoGroupsRefreshID) {
                guard !Task.isCancelled else { return }
                cards.todoGroups = FlowDashboardTodoGroupBuilder(
                    calendar: calendar,
                    dayBoundary: dayBoundary
                ).build(from: todos)
            }
            .task(id: trendRefreshID) {
                guard cards.requestsTrend, !Task.isCancelled else { return }
                refreshTrend(now: .now)
            }
    }

    private var snapshotRefreshID: FlowDashboardRefreshID {
        FlowDashboardRefreshID(
            sessionCount: sessions.count,
            latestSessionUpdate: sessions.prefix(2).map { activeFlowStore.dashboardDataUpdatedAt(for: $0) }.max(),
            breakCount: flowBreaks.count,
            latestBreakUpdate: flowBreaks.first?.updatedAt,
            areaCount: areas.count,
            latestAreaUpdate: areas.first?.updatedAt,
            activeSessionID: activeFlowStore.activeSession?.id,
            timerState: MacFlowDashboardRuntimeRevision(activeFlowStore.timerState),
            todos: todoGroupsRefreshID,
            calendar: calendar,
            dayBoundaryHour: dayBoundary.hour,
            dayRevision: dayRevision,
            persistenceRevision: persistenceRevision
        )
    }

    private var todoGroupsRefreshID: FlowDashboardTodoRefreshID {
        FlowDashboardTodoRefreshID(
            todoCount: todos.count,
            latestTodoUpdate: todos.first?.updatedAt,
            calendar: calendar,
            dayBoundaryHour: dayBoundary.hour,
            dayRevision: dayRevision,
            persistenceRevision: taskRevision
        )
    }

    private var habitPreparationID: FlowDashboardHabitPreparationID {
        FlowDashboardHabitPreparationID(
            areaCount: areas.count,
            latestAreaUpdate: areas.first?.updatedAt,
            todos: todoGroupsRefreshID,
            projectRevisions: projects.map {
                FlowDashboardProjectHabitRevision(
                    id: $0.id, updatedAt: $0.updatedAt, completedAt: $0.completedAt,
                    areaUpdatedAt: $0.area?.updatedAt, areaArchivedAt: $0.area?.archivedAt
                )
            }.sorted { $0.id.uuidString < $1.id.uuidString }
        )
    }

    private var trendRefreshID: FlowDashboardTrendRefreshID? {
        guard cards.requestsTrend else { return nil }
        return FlowDashboardTrendRefreshID(snapshot: snapshotRefreshID, todos: todoGroupsRefreshID)
    }

    private func refreshDashboardCache() async {
        guard !Task.isCancelled else { return }
        let request = snapshotRefreshID
        do {
            // Actions and persisted query revisions reread through an isolated
            // context. Visible clock projections reuse these immutable records.
            let inputDate = Date.now
            let inputDay = dayBoundary.day(containing: inputDate, calendar: calendar)
            let input = try await FlowDashboardProjectionActor.loadInput(
                modelContainer: modelContext.container,
                date: inputDate,
                calendar: calendar,
                dayBoundary: dayBoundary
            )
            guard !Task.isCancelled, request == snapshotRefreshID else { return }
            await refreshSnapshot(input: input, request: request, now: .now)

            while !Task.isCancelled, request == snapshotRefreshID,
                  activeFlowStore.phase == .focusing || activeFlowStore.phase == .breakTime ||
                    AppRefreshSchedule.nextFocusedMinute(after: .now, timerState: activeFlowStore.timerState) != nil {
                let deadline = AppRefreshSchedule.nextProjectionRefresh(
                    after: .now, timerState: activeFlowStore.timerState, calendar: calendar, dayBoundary: dayBoundary
                )
                try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow)))
                guard !Task.isCancelled, request == snapshotRefreshID,
                      dayBoundary.day(containing: .now, calendar: calendar) == inputDay else { return }
                await refreshSnapshot(input: input, request: request, now: .now)
            }
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return }
            PersistenceIssueCenter.shared.log(error, operation: .dataLoad)
        }
    }

    private func refreshSnapshot(
        input: FlowDashboardInput,
        request: FlowDashboardRefreshID,
        now: Date
    ) async {
        let projection = await FlowDashboardProjectionActor.project(
            input: input,
            date: now,
            calendar: calendar,
            dayBoundary: dayBoundary,
            activeSessionID: activeFlowStore.activeSession?.id,
            activeFocusSeconds: activeFlowStore.actualFocusSeconds(now: now),
            visualIdentityID: DailyFlowIdentity.resolve(from: areas)
        )
        guard !Task.isCancelled, request == snapshotRefreshID,
              let value = projection.materialize(sessions: sessions, breaks: flowBreaks) else { return }
        cards.apply(value)
    }

    private func refreshTrend(now: Date) {
        let builder = DashboardStatisticsBuilder(calendar: calendar, dayBoundary: dayBoundary)
        cards.trend = FlowDashboardTrend(
            days: builder.days(count: 7, endingOn: now, sessions: sessions, breaks: flowBreaks),
            comparison: builder.comparison(on: now, sessions: sessions, breaks: flowBreaks, todos: todos)
        )
    }

    private func prepareTodayHabits() async {
        try? await Task.sleep(for: .milliseconds(220))
        guard !Task.isCancelled else { return }
        let now = Date.now
        let today = dayBoundary.day(containing: now, calendar: calendar)
        do {
            _ = try HabitTodoMaterializer(calendar: calendar, dayBoundary: dayBoundary).materialize(
                areas: areas,
                dates: [today],
                modelContext: modelContext,
                now: now,
                knownTodos: todos,
                reconcilesDuplicates: false
            )
        } catch {
            modelContext.rollback()
            PersistenceIssueCenter.shared.report(error, operation: .habitMaterialization)
        }
    }
}

struct FlowDashboardTrend {
    let days: [DashboardStatisticsDay]
    let comparison: DashboardStatisticsComparison
}

private struct FlowDashboardDayScheduleID: Equatable {
    let calendar: Calendar
    let boundary: Int
    let revision: Int
}

private struct FlowDashboardRefreshID: Equatable {
    let sessionCount: Int
    let latestSessionUpdate: Date?
    let breakCount: Int
    let latestBreakUpdate: Date?
    let areaCount: Int
    let latestAreaUpdate: Date?
    let activeSessionID: UUID?
    let timerState: MacFlowDashboardRuntimeRevision
    let todos: FlowDashboardTodoRefreshID
    let calendar: Calendar
    let dayBoundaryHour: Int
    let dayRevision: Int
    let persistenceRevision: Int
}

private struct FlowDashboardTodoRefreshID: Hashable {
    let todoCount: Int
    let latestTodoUpdate: Date?
    let calendar: Calendar
    let dayBoundaryHour: Int
    let dayRevision: Int
    let persistenceRevision: Int
}

private struct FlowDashboardTrendRefreshID: Equatable {
    let snapshot: FlowDashboardRefreshID
    let todos: FlowDashboardTodoRefreshID
}

private struct FlowDashboardProjectHabitRevision: Hashable {
    let id: UUID
    let updatedAt: Date
    let completedAt: Date?
    let areaUpdatedAt: Date?
    let areaArchivedAt: Date?
}

private struct FlowDashboardHabitPreparationID: Hashable {
    let areaCount: Int
    let latestAreaUpdate: Date?
    let todos: FlowDashboardTodoRefreshID
    let projectRevisions: [FlowDashboardProjectHabitRevision]
}

/// Recorded input changes with elapsed anchors and phases, not the focus plan.
struct MacFlowDashboardRuntimeRevision: Equatable {
    private let state: FlowTimerState?

    init(_ state: FlowTimerState?) {
        var normalized = state
        normalized?.mode = .twentyFiveFive
        normalized?.plannedEndAt = .distantPast
        normalized?.plannedFocusDurationSeconds = 0
        normalized?.plannedBreakDurationSeconds = 0
        self.state = normalized
    }
}
#endif

#if os(iOS)
import Combine
import CoreData
import SwiftData
import SwiftUI

/// Active-only data lifetime, independent of mobile sheet and viewport state.
struct IOSFlowDashboardData: View, Equatable {
    @Environment(\.calendar) private var calendar
    @Environment(\.appDayBoundary) private var dayBoundary
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var activeFlowStore: ActiveFlowStore
    let cards: IOSFlowDashboardCards

    @State private var areas: [Area] = []
    @State private var projects: [Project] = []
    @State private var todos: [Todo] = []
    @State private var contextLoaded = false
    @State private var loadsQueries = false
    @State private var preparationRevision = 0
    @State private var persistenceRevision = 0

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.cards === rhs.cards
    }

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .background {
                if loadsQueries {
                    IOSFlowContextQuery(date: queryDate, calendar: calendar) { areas, projects, todos in
                        self.areas = areas
                        self.projects = projects
                        self.todos = todos
                        contextLoaded = true
                        cards.activeAreas = activeAreas
                    }
                    .id(queryDay)
                    IOSFlowRecentRecordsQuery(date: queryDate, calendar: calendar) { records in
                        cards.recentRecords = records
                    }
                    .id(queryDay)
                }
            }
            .task {
                await Task.yield()
                guard !Task.isCancelled else { return }
                refreshWallClock()
                loadsQueries = true
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSSystemClockDidChange)
                .merge(with: NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange))) { _ in
                refreshWallClock()
                reconcileSelectedTodo()
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                preparationRevision += 1
            }
            .task(id: selectedContextRevision) {
                guard !Task.isCancelled else { return }
                resolveSelectedContext()
            }
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)
                .merge(with: NotificationCenter.default.publisher(for: .NSPersistentStoreRemoteChange))
                .receive(on: RunLoop.main)) { notification in
                guard PersistenceChangeScope.affects(notification, entities: [
                    "FlowSession", "FlowSegment", "FlowBreak", "Todo", "Direction", "Project"
                ]) else { return }
                persistenceRevision &+= 1
            }
            .task(id: logicalDayRequest) {
                while !Task.isCancelled {
                    let deadline = AppRefreshSchedule.nextLogicalDay(after: .now, calendar: calendar, dayBoundary: dayBoundary)
                    do { try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow))) }
                    catch { return }
                    guard !Task.isCancelled else { return }
                    preparationRevision &+= 1
                    reconcileSelectedTodo()
                }
            }
            .task(id: preparationTaskID) {
                await prepareTodayAfterPresentation()
            }
            .task(id: dashboardSnapshotRefreshID) {
                await refreshDashboardCache()
            }
            .task(id: todoGroupsRefreshID) {
                await refreshTodoGroupsCache()
            }
            .task(id: trendRefreshID) {
                await refreshTrend()
            }
            .task(id: activeFlowStore.timerState == nil) {
                guard !Task.isCancelled, activeFlowStore.timerState == nil else { return }
                reconcileSelectedTodo()
            }
            .task(id: cards.requestedAppDay) {
                guard !Task.isCancelled, cards.requestedAppDay != nil else { return }
                preparationRevision &+= 1
                reconcileSelectedTodo()
            }
    }

    private var recentRecords: IOSFlowRecentRecords? { cards.recentRecords }
    private var wallClockRevision: Date { cards.wallClockRevision }

    private func refreshWallClock() {
        cards.wallClockRevision = .now
    }

    private var activeAreas: [Area] {
        areas.filter { !$0.isArchived }.sorted { lhs, rhs in
            if lhs.sortIndex != rhs.sortIndex { return lhs.sortIndex < rhs.sortIndex }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private var selectedContextRevision: IOSFlowSelectedContextRevision {
        IOSFlowSelectedContextRevision(
            isReady: contextLoaded,
            selectedTodoID: activeFlowStore.selectedTodoID,
            selectedAreaID: activeFlowStore.selectedAreaID,
            todos: todoRevisions,
            areas: areaRevisions
        )
    }

    private func resolveSelectedContext() {
        guard contextLoaded else { return }
        // Resolve only when selection or query data changes. Timer ticks receive
        // these captured models and never traverse the dashboard's Task list.
        let todo = todos.first { $0.id == activeFlowStore.selectedTodoID }
        let area = todo?.area ?? areas.first { $0.id == activeFlowStore.selectedAreaID }
        if cards.selectedTodo !== todo { cards.selectedTodo = todo }
        if cards.selectedArea !== area { cards.selectedArea = area }
    }

    private var queryDate: Date { queryDay }
    private var queryDay: Date {
        // Renew the bounded query windows at the app-day boundary.
        _ = preparationRevision
        return dayBoundary.day(containing: .now, calendar: calendar)
    }

    private var logicalDayRequest: IOSFlowLogicalDayRequest {
        IOSFlowLogicalDayRequest(calendar: calendar,
                                 dayBoundaryHour: dayBoundary.hour, wallClockRevision: wallClockRevision)
    }

    private var areaRevisions: [IOSFlowRecordRevision] {
        areas.map { IOSFlowRecordRevision(id: $0.id, updatedAt: $0.updatedAt, areaID: nil) }
    }

    private var todoRevisions: [IOSFlowRecordRevision] {
        todos.map { IOSFlowRecordRevision(id: $0.id, updatedAt: $0.updatedAt, areaID: $0.area?.id) }
    }

    private var dashboardSnapshotRefreshID: IOSFlowDashboardRefreshID {
        IOSFlowDashboardRefreshID(
            recordsRevision: recentRecords?.revision,
            areas: areaRevisions,
            activeSessionID: activeFlowStore.activeSession?.id,
            timerState: activeFlowStore.timerState,
            todos: todoGroupsRefreshID,
            calendar: calendar,
            dayBoundaryHour: dayBoundary.hour,
            wallClockRevision: wallClockRevision,
            preparationRevision: preparationRevision,
            persistenceRevision: persistenceRevision
        )
    }

    private var preparationTaskID: IOSFlowPreparationID {
        IOSFlowPreparationID(
            isReady: contextLoaded,
            areas: areaRevisions,
            todos: todoRevisions,
            projectRevisions: projects.map {
                IOSFlowProjectRevision(
                    id: $0.id, updatedAt: $0.updatedAt, completedAt: $0.completedAt,
                    areaUpdatedAt: $0.area?.updatedAt, areaArchivedAt: $0.area?.archivedAt
                )
            }.sorted { $0.id.uuidString < $1.id.uuidString },
            revision: preparationRevision
        )
    }

    private var todoGroupsRefreshID: IOSFlowTodoRefreshID {
        IOSFlowTodoRefreshID(
            isReady: contextLoaded,
            todos: todoRevisions,
            calendar: calendar,
            dayBoundaryHour: dayBoundary.hour,
            preparationRevision: preparationRevision
        )
    }

    @MainActor
    private func prepareTodayAfterPresentation() async {
        guard contextLoaded else { return }
        await Task.yield()
        guard !Task.isCancelled, contextLoaded else { return }
        prepareToday()
        reconcileSelectedTodo()
        configureInitialContextIfNeeded()
    }

    @MainActor
    private func refreshDashboardCache() async {
        guard contextLoaded, !Task.isCancelled, let recentRecords else { return }
        let request = dashboardSnapshotRefreshID
        do {
            let input = try await FlowDashboardProjectionActor.loadInput(
                modelContainer: modelContext.container,
                date: .now,
                calendar: calendar,
                dayBoundary: dayBoundary
            )
            guard !Task.isCancelled, request == dashboardSnapshotRefreshID else { return }

            // Reuse immutable input for visible growth. The actor rereads only
            // for data/command/foreground events, never for presentation ticks.
            repeat {
                let date = Date.now
                let projection = await FlowDashboardProjectionActor.project(
                    input: input,
                    date: date,
                    calendar: calendar,
                    dayBoundary: dayBoundary,
                    activeSessionID: activeFlowStore.activeSession?.id,
                    activeFocusSeconds: activeFlowStore.actualFocusSeconds(now: date),
                    visualIdentityID: DailyFlowIdentity.resolve(from: areas)
                )
                guard !Task.isCancelled, request == dashboardSnapshotRefreshID else { return }
                if let snapshot = projection.materialize(sessions: recentRecords.sessions, breaks: recentRecords.breaks) {
                    cards.apply(snapshot)
                }
                let deadline = AppRefreshSchedule.nextProjectionRefresh(
                    after: date, timerState: activeFlowStore.timerState,
                    calendar: calendar, dayBoundary: dayBoundary
                )
                try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow)))
                // The logical-day task restarts this request and rereads its input.
                guard dayBoundary.day(containing: .now, calendar: calendar)
                    == dayBoundary.day(containing: date, calendar: calendar) else { return }
            } while !Task.isCancelled && request == dashboardSnapshotRefreshID
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, request == dashboardSnapshotRefreshID else { return }
            PersistenceIssueCenter.shared.log(error, operation: .dataLoad)
        }
    }

    @MainActor
    private func refreshTodoGroupsCache() async {
        guard contextLoaded else { return }

        if cards.todoGroups == nil { await Task.yield() }
        guard !Task.isCancelled else { return }

        cards.todoGroups = FlowDashboardTodoGroupBuilder(
            calendar: calendar,
            dayBoundary: dayBoundary
        ).build(from: todos)
    }

    private var trendRefreshID: IOSFlowTrendRefreshID? {
        guard contextLoaded, cards.requestsTrend else { return nil }
        return IOSFlowTrendRefreshID(dashboard: dashboardSnapshotRefreshID, groups: todoGroupsRefreshID)
    }

    @MainActor
    private func refreshTrend() async {
        guard let request = trendRefreshID, let recentRecords else { return }
        await Task.yield()
        guard !Task.isCancelled, request == trendRefreshID else { return }
        let builder = DashboardStatisticsBuilder(calendar: calendar, dayBoundary: dayBoundary)
        do {
            repeat {
                let now = Date.now
                let value = IOSFlowDashboardCards.Trend(
                    days: builder.days(count: 7, endingOn: now, sessions: recentRecords.sessions, breaks: recentRecords.breaks),
                    comparison: builder.comparison(on: now, sessions: recentRecords.sessions, breaks: recentRecords.breaks, todos: todos)
                )
                guard !Task.isCancelled, request == trendRefreshID else { return }
                cards.trend = value
                let deadline = AppRefreshSchedule.nextProjectionRefresh(
                    after: now, timerState: activeFlowStore.timerState, calendar: calendar, dayBoundary: dayBoundary
                )
                try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow)))
                guard dayBoundary.day(containing: .now, calendar: calendar)
                    == dayBoundary.day(containing: now, calendar: calendar) else { return }
            } while !Task.isCancelled && request == trendRefreshID
        } catch { }
    }

    private func prepareToday() {
        let inbox = DefaultAreas.existingTaskInbox(in: areas) ?? {
            let area = DefaultAreas.makeTaskInbox()
            modelContext.insert(area)
            return area
        }()
        _ = inbox
        let now = Date.now
        let today = dayBoundary.day(containing: now, calendar: calendar)
        do {
            _ = try HabitTodoMaterializer(
                calendar: calendar,
                dayBoundary: dayBoundary
            ).materialize(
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

    private func configureInitialContextIfNeeded() {
        guard activeFlowStore.selectedAreaID == nil else { return }
        // A retained card may describe data from before Flow became visible.
        let groups = FlowDashboardTodoGroupBuilder(
            calendar: calendar,
            dayBoundary: dayBoundary
        ).build(from: todos)
        if let todo = groups.all.first(where: { !$0.isCompleted }), let area = todo.area {
            activeFlowStore.configure(area: area, todo: todo)
        } else if let area = activeAreas.first {
            activeFlowStore.configure(area: area, todo: nil)
        }
    }

    private func reconcileSelectedTodo(now: Date = .now) {
        guard contextLoaded else { return }
        activeFlowStore.reconcileSelectedTodoForCurrentDay(
            todos: todos,
            areas: areas,
            now: now,
            calendar: calendar,
            dayBoundary: dayBoundary
        )
    }

}

private struct IOSFlowSelectedContextRevision: Hashable {
    let isReady: Bool
    let selectedTodoID: UUID?
    let selectedAreaID: UUID?
    let todos: [IOSFlowRecordRevision]
    let areas: [IOSFlowRecordRevision]
}

private struct IOSFlowDashboardRefreshID: Equatable {
    let recordsRevision: IOSFlowRecentRecordsRevision?
    let areas: [IOSFlowRecordRevision]
    let activeSessionID: UUID?
    let timerState: FlowTimerState?
    let todos: IOSFlowTodoRefreshID
    let calendar: Calendar
    let dayBoundaryHour: Int
    let wallClockRevision: Date
    let preparationRevision: Int
    let persistenceRevision: Int
}

private struct IOSFlowTodoRefreshID: Hashable {
    let isReady: Bool
    let todos: [IOSFlowRecordRevision]
    let calendar: Calendar
    let dayBoundaryHour: Int
    let preparationRevision: Int
}

private struct IOSFlowPreparationID: Hashable {
    let isReady: Bool
    let areas: [IOSFlowRecordRevision]
    let todos: [IOSFlowRecordRevision]
    let projectRevisions: [IOSFlowProjectRevision]
    let revision: Int
}

private struct IOSFlowProjectRevision: Hashable {
    let id: UUID
    let updatedAt: Date
    let completedAt: Date?
    let areaUpdatedAt: Date?
    let areaArchivedAt: Date?
}

private struct IOSFlowRecordRevision: Hashable {
    let id: UUID
    let updatedAt: Date
    let areaID: UUID?
}

private struct IOSFlowLogicalDayRequest: Hashable {
    let calendar: Calendar
    let dayBoundaryHour: Int
    let wallClockRevision: Date
}

private struct IOSFlowTrendRefreshID: Equatable {
    let dashboard: IOSFlowDashboardRefreshID
    let groups: IOSFlowTodoRefreshID
}

#endif

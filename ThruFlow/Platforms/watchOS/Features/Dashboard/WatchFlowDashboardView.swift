#if os(watchOS)
import Combine
import Foundation
import SwiftData
import SwiftUI

struct WatchFlowDashboardView: View {
    @Environment(\.appDayBoundary) private var dayBoundary
    @Environment(\.calendar) private var calendar
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var activeFlowStore: ActiveFlowStore

    @Query(sort: \Area.sortIndex) private var areas: [Area]
    @Query(sort: \Project.createdAt) private var projects: [Project]
    @Query private var todos: [Todo]

    private let todoSorter = FlowDashboardTodoSorter()
    @State private var selectedPage = WatchDashboardPage.timer
    @State private var wallClockRevision = Date.now

    init() {
        let page: WatchDashboardPage = switch ScreenshotMode.initialScreen() {
        case .tasks: .tasks
        case .statistics, .statisticsTrend, .statisticsBreakdown, .statisticsDots: .statistics
        case .flow, .history, .directions: .timer
        }
        _selectedPage = State(initialValue: page)
    }

    var body: some View {
        NavigationStack {
            TabView(selection: $selectedPage) {
                WatchTimerView(isVisible: selectedPage == .timer && scenePhase == .active)
                    .tag(WatchDashboardPage.timer)

                WatchFlowStreamView(isVisible: selectedPage == .flow && scenePhase == .active)
                    .tag(WatchDashboardPage.flow)

#if THRUFLOW_LOCAL_BETA
                DayActivityPanel().tag(WatchDashboardPage.activities)
#endif
                WatchTasksView()
                    .tag(WatchDashboardPage.tasks)

                WatchStatisticsView(isVisible: selectedPage == .statistics && scenePhase == .active)
                    .tag(WatchDashboardPage.statistics)
            }
            .tabViewStyle(.verticalPage(transitionStyle: .blur))
        }
        .task(id: logicalDayRequest) {
            guard scenePhase == .active else { return }
            repeat {
                prepareToday()
                activeFlowStore.reconcileSelectedTodoForCurrentDay(
                    todos: todos, areas: areas, calendar: calendar, dayBoundary: dayBoundary
                )
                configureInitialContextIfNeeded()
                let deadline = AppRefreshSchedule.nextLogicalDay(after: .now, calendar: calendar, dayBoundary: dayBoundary)
                do { try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow))) }
                catch { return }
            } while !Task.isCancelled && scenePhase == .active
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemClockDidChange)
            .merge(with: NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange))) { _ in
            wallClockRevision = .now
        }
        .onChange(of: areas.map(\.id)) {
            prepareToday()
            configureInitialContextIfNeeded()
        }
        .onChange(of: todos.map(\.id)) {
            configureInitialContextIfNeeded()
        }
        .onChange(of: projectMaterializationRevisions) { _, _ in
            prepareToday()
            configureInitialContextIfNeeded()
        }
    }

    private var logicalDayRequest: WatchLogicalDayRequest {
        WatchLogicalDayRequest(isActive: scenePhase == .active, calendar: calendar,
                               dayBoundaryHour: dayBoundary.hour, wallClockRevision: wallClockRevision)
    }

    private var projectMaterializationRevisions: [WatchProjectMaterializationRevision] {
        projects.map {
            WatchProjectMaterializationRevision(
                id: $0.id, updatedAt: $0.updatedAt, completedAt: $0.completedAt,
                areaUpdatedAt: $0.area?.updatedAt, areaArchivedAt: $0.area?.archivedAt
            )
        }.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    private var activeAreas: [Area] {
        areas.filter { $0.archivedAt == nil }
    }

    private var todayTodos: [Todo] {
        todoSorter.sorted(
            todos.filter {
                TodayTodoFilter(
                    calendar: calendar,
                    dayBoundary: dayBoundary
                ).includes($0)
            }
        )
    }

    private func prepareToday() {
        let today = dayBoundary.day(containing: .now, calendar: calendar)
        do {
            if let inbox = try DefaultAreas.bootstrapIfNoActiveArea(modelContext: modelContext),
               activeFlowStore.timerState == nil, activeFlowStore.selectedAreaID == nil {
                activeFlowStore.configure(area: inbox, todo: nil)
            }
            _ = try HabitTodoMaterializer(
                calendar: calendar,
                dayBoundary: dayBoundary
            ).materialize(
                areas: activeAreas,
                dates: [today],
                modelContext: modelContext
            )
        } catch {
            modelContext.rollback()
            PersistenceIssueCenter.shared.report(error, operation: .habitMaterialization)
        }
    }

    private func configureInitialContextIfNeeded() {
        guard activeFlowStore.selectedAreaID == nil else { return }

        if let todo = todayTodos.first(where: { !$0.isCompleted }),
           let area = todo.area {
            activeFlowStore.configure(area: area, todo: todo)
        } else if let area = activeAreas.first {
            activeFlowStore.configure(area: area, todo: nil)
        }
    }

}

private enum WatchDashboardPage: Hashable {
    case timer
    case activities
    case flow
    case tasks
    case statistics
}

private struct WatchLogicalDayRequest: Equatable {
    let isActive: Bool
    let calendar: Calendar
    let dayBoundaryHour: Int
    let wallClockRevision: Date
}

private struct WatchProjectMaterializationRevision: Hashable {
    let id: UUID
    let updatedAt: Date
    let completedAt: Date?
    let areaUpdatedAt: Date?
    let areaArchivedAt: Date?
}
#endif

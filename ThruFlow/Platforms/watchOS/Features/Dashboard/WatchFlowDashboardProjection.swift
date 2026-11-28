#if os(watchOS)
import Combine
import CoreData
import SwiftData
import SwiftUI

/// Each visible Watch page owns its projection. Date ticks never refetch history;
/// committed changes and logical-day changes replace the immutable input.
struct WatchFlowDashboardProjection<Content: View>: View {
    @Environment(\.appDayBoundary) private var dayBoundary
    @Environment(\.calendar) private var calendar
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var activeFlowStore: ActiveFlowStore
    @Query(sort: \Area.updatedAt) private var areas: [Area]
    @Query(sort: \Todo.updatedAt) private var todos: [Todo]
    @Query(sort: \FlowSession.updatedAt) private var sessions: [FlowSession]
    @Query(sort: \FlowBreak.updatedAt) private var flowBreaks: [FlowBreak]

    let isVisible: Bool
    @ViewBuilder let content: (FlowDashboardSnapshot) -> Content
    @State private var snapshot = FlowDashboardSnapshot.empty()
    @State private var persistenceRevision = 0
    @State private var wallClockRevision = Date.now

    var body: some View {
        content(snapshot)
            .task(id: request) { await refresh() }
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)
                .merge(with: NotificationCenter.default.publisher(for: .NSPersistentStoreRemoteChange))
                .receive(on: RunLoop.main)) { notification in
                guard isVisible, PersistenceChangeScope.affects(notification, entities: [
                    "FlowSession", "FlowSegment", "FlowBreak", "Todo", "Direction", "Project"
                ], container: modelContext.container) else { return }
                persistenceRevision &+= 1
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSSystemClockDidChange)
                .merge(with: NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange))) { _ in
                guard isVisible else { return }
                wallClockRevision = .now
            }
    }

    private var request: WatchFlowProjectionRequest {
        WatchFlowProjectionRequest(
            isVisible: isVisible, calendar: calendar, dayBoundaryHour: dayBoundary.hour,
            timerState: activeFlowStore.timerState, activeSessionID: activeFlowStore.activeSession?.id,
            areas: areas.map { .init(id: $0.id, updatedAt: $0.updatedAt) },
            todos: todos.map { .init(id: $0.id, updatedAt: $0.updatedAt) },
            sessions: sessions.map { .init(id: $0.id, updatedAt: $0.updatedAt) },
            breaks: flowBreaks.map { .init(id: $0.id, updatedAt: $0.updatedAt) },
            persistenceRevision: persistenceRevision, wallClockRevision: wallClockRevision
        )
    }

    @MainActor private func refresh() async {
        guard isVisible, !Task.isCancelled else { return }
        let requested = request
        do {
            repeat {
                let date = Date.now
                let day = dayBoundary.day(containing: date, calendar: calendar)
                let input = try await FlowDashboardProjectionActor.loadInput(
                    modelContainer: modelContext.container, date: date,
                    calendar: calendar, dayBoundary: dayBoundary
                )
                guard !Task.isCancelled, isVisible, requested == request else { return }
                repeat {
                    let now = Date.now
                    let projection = await FlowDashboardProjectionActor.project(
                        input: input, date: now, calendar: calendar, dayBoundary: dayBoundary,
                        activeSessionID: activeFlowStore.activeSession?.id,
                        activeFocusSeconds: activeFlowStore.actualFocusSeconds(now: now),
                        visualIdentityID: DailyFlowIdentity.resolve(from: areas)
                    )
                    guard !Task.isCancelled, isVisible, requested == request else { return }
                    if let value = projection.materialize(sessions: sessions, breaks: flowBreaks) {
                        snapshot = value
                    }
                    let deadline = AppRefreshSchedule.nextProjectionRefresh(
                        after: now, timerState: activeFlowStore.timerState,
                        calendar: calendar, dayBoundary: dayBoundary
                    )
                    try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow)))
                    guard !Task.isCancelled, isVisible, requested == request else { return }
                } while dayBoundary.day(containing: .now, calendar: calendar) == day
            } while !Task.isCancelled && isVisible && requested == request
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, isVisible, requested == request else { return }
            PersistenceIssueCenter.shared.log(error, operation: .dataLoad)
        }
    }
}

private struct WatchFlowProjectionRequest: Equatable {
    struct Record: Equatable {
        let id: UUID
        let updatedAt: Date
    }
    let isVisible: Bool
    let calendar: Calendar
    let dayBoundaryHour: Int
    let timerState: FlowTimerState?
    let activeSessionID: UUID?
    let areas: [Record]
    let todos: [Record]
    let sessions: [Record]
    let breaks: [Record]
    let persistenceRevision: Int
    let wallClockRevision: Date
}
#endif

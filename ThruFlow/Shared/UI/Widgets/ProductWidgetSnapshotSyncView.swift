#if os(iOS) || os(macOS)
import Combine
import CoreData
import SwiftData
import SwiftUI
import WidgetKit

struct ProductWidgetSnapshotSyncView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appDayBoundary) private var dayBoundary
    @Environment(\.calendar) private var calendar
    @Environment(\.modelContext) private var modelContext
    @State private var revisions = ProductWidgetSnapshotRevisions()
    @State private var clock = Date.now
    @State private var tasksRunner = ProductWidgetSnapshotRequestRunner()
    @State private var dotsRunner = ProductWidgetSnapshotRequestRunner()

    private var tasksRequest: ProductWidgetSnapshotRequest { request(revision: revisions.tasks) }
    private var dotsRequest: ProductWidgetSnapshotRequest { request(revision: revisions.dots) }

    private func request(revision: Int) -> ProductWidgetSnapshotRequest {
        ProductWidgetSnapshotRequest(calendar: calendar, dayBoundary: dayBoundary,
                                     logicalDay: dayBoundary.day(containing: clock, calendar: calendar), revision: revision)
    }

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .task(id: tasksRequest) {
                guard !ScreenshotMode.isEnabled(), !AppModelContainerFactory.usesDemoData else { return }
                let request = tasksRequest
                let container = modelContext.container
                await tasksRunner.run {
                    try await ProductWidgetProjectionActor.tasks(container: container, now: .now,
                        calendar: request.calendar, dayBoundary: request.dayBoundary)
                } publish: { snapshot in
                    guard request == tasksRequest, !Task.isCancelled else { return }
                    var snapshot = snapshot
                    snapshot.generatedAt = .now
                    ProductWidgetSnapshotStore().saveTasks(snapshot)
                    WidgetCenter.shared.reloadTimelines(ofKind: ProductWidgetSnapshotStore.tasksWidgetKind)
                }
            }
            .task(id: dotsRequest) {
                guard !ScreenshotMode.isEnabled(), !AppModelContainerFactory.usesDemoData else { return }
                let request = dotsRequest
                let container = modelContext.container
                await dotsRunner.run {
                    try await ProductWidgetProjectionActor.dots(container: container, now: .now,
                        calendar: request.calendar, dayBoundary: request.dayBoundary)
                } publish: { snapshot in
                    guard request == dotsRequest, !Task.isCancelled else { return }
                    var snapshot = snapshot
                    snapshot.generatedAt = .now
                    ProductWidgetSnapshotStore().saveDots(snapshot)
                    WidgetCenter.shared.reloadTimelines(ofKind: ProductWidgetSnapshotStore.dotsWidgetKind)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)
                .merge(with: NotificationCenter.default.publisher(for: .NSPersistentStoreRemoteChange))
                .receive(on: RunLoop.main)) { notification in
                    revisions.recordChange(notification)
                }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
                .merge(with: NotificationCenter.default.publisher(for: .NSSystemClockDidChange))
                .merge(with: NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange))) { _ in
                    clock = .now
                    revisions.refreshAll()
                }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    clock = .now
                    revisions.refreshAll()
                }
            }
            .task(id: ProductWidgetDaySchedule(active: scenePhase == .active, calendar: calendar,
                                               dayBoundary: dayBoundary, clock: clock)) {
                guard scenePhase == .active, !ScreenshotMode.isEnabled() else { return }
                let next = AppRefreshSchedule.nextLogicalDay(after: .now, calendar: calendar, dayBoundary: dayBoundary)
                do {
                    try await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow)))
                    guard !Task.isCancelled else { return }
                    clock = .now
                } catch { }
            }
    }
}

private struct ProductWidgetDaySchedule: Equatable {
    let active: Bool
    let calendar: Calendar
    let dayBoundary: AppDayBoundary
    let clock: Date
}
#endif

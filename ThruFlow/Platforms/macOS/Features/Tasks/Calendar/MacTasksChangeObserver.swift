#if os(macOS)
import Combine
import CoreData
import SwiftData
import SwiftUI

/// The observer stays mounted with the workspace. Its day deadline runs only when visible.
struct MacTasksChangeObserver: View {
    @Environment(\.calendar) private var calendar
    @Environment(\.appDayBoundary) private var dayBoundary

    let active: Bool
    @Binding var clock: Date
    @Binding var persistenceRevision: Int

    var body: some View {
        Color.clear
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)
                .merge(with: NotificationCenter.default.publisher(for: .NSPersistentStoreRemoteChange))
                .receive(on: RunLoop.main)) { notification in
                    guard PersistenceChangeScope.affects(notification, entities: ["Todo", "Direction", "Project"]) else { return }
                    persistenceRevision &+= 1
                }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
                .merge(with: NotificationCenter.default.publisher(for: .NSSystemClockDidChange))
                .merge(with: NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange))) { _ in
                    clock = .now
                }
            .task(id: MacTaskDayScheduleID(calendar: calendar, boundary: dayBoundary.hour,
                                          revision: clock, active: active)) {
                guard active else { return }
                let next = AppRefreshSchedule.nextLogicalDay(after: .now, calendar: calendar, dayBoundary: dayBoundary)
                do {
                    try await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow)))
                    guard !Task.isCancelled else { return }
                    clock = .now
                } catch { }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct MacTaskDayScheduleID: Equatable {
    let calendar: Calendar
    let boundary: Int
    let revision: Date
    let active: Bool
}

#endif

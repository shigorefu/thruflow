// Supplemental optimized-source probe; this is not the GUI app executable.
// Compile against the app target's SwiftFileList, excluding ThruFlowApp.swift.
// Real ActiveFlowStore and SwiftData code; no production container, widgets,
// system notifications, credentials, or standard app preferences are opened.
import Combine
import Foundation
import SwiftData

private struct ProbeNotifications: FlowNotificationService {
    func requestAuthorizationIfNeeded() {}
    func scheduleFocusFinished(mode: FlowMode, focusedSeconds: Int, fireDate: Date) {}
    func scheduleBreakFinished(fireDate: Date) {}
    func scheduleRunningTooLong(phase: FlowNotificationPhase, fireDate: Date) {}
    func cancelPendingFlowNotifications() {}
    func clearBadge() {}
}

@main
@MainActor
struct PerformanceFlowProbe {
    static func main() async throws {
        let args = CommandLine.arguments
        guard args.count == 4, args[3] == "--uitesting",
              ["idle-sync", "active-sync", "active-hidden"].contains(args[1]),
              let seconds = Double(args[2]), seconds > 0, seconds <= 180 else {
            fatalError("Usage: probe idle-sync|active-sync|active-hidden SECONDS (0...180) --uitesting")
        }
        // Existing production-code bypass returns before any Keychain access.
        precondition(FlowRecordingDevice.id == "isolated-preview")
        let schema = Schema([Area.self, Project.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(
            schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)])
        let suite = "com.shigorefu.thruflow.performance.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let events = NotificationCenter()
        let store = ActiveFlowStore(defaults: defaults, notifications: ProbeNotifications(),
                                    liveActivities: NoopLiveActivityService(),
                                    persistenceNotificationCenter: events)
        let context = container.mainContext
        let area = Area(name: "Isolated benchmark", type: .neutral)
        context.insert(area)
        try context.save()
        if args[1] != "idle-sync" {
            store.configure(area: area, todo: nil)
            store.start(area: area, todo: nil, modelContext: context)
            precondition(store.activeSession != nil && store.timerState != nil)
        }
        store.beginSynchronization(modelContext: context)
        if args[1] == "active-hidden" { store.endSynchronization() }
        var publications = 0
        let receipt = store.objectWillChange.sink { publications += 1 }
        let sessionID = store.activeSession?.id
        // Prove both run-loop timers and MainActor jobs can execute before READY.
        // A synchronous RunLoop.run() from @MainActor would starve actor work.
        var preflightTimerRan = false
        var preflightActorRan = false
        let preflightTimer = Timer.scheduledTimer(withTimeInterval: 0.01, repeats: false) { _ in
            preflightTimerRan = true
        }
        Task { @MainActor in preflightActorRan = true }
        try await Task.sleep(for: .milliseconds(100))
        preflightTimer.invalidate()
        precondition(preflightTimerRan && preflightActorRan, "Probe event loop is not operational")
        FileHandle.standardError.write(Data("READY pid=\(ProcessInfo.processInfo.processIdentifier) scenario=\(args[1])\n".utf8))
        let started = Date()
        try await Task.sleep(for: .seconds(seconds))
        store.endSynchronization()
        withExtendedLifetime(receipt) {}
        precondition(store.activeSession?.id == sessionID)
        let result: [String: Any] = ["scenario": args[1], "elapsed_seconds": Date().timeIntervalSince(started),
                                    "store_publications": publications,
                                    "active_session_count": try context.fetchCount(FetchDescriptor<FlowSession>()),
                                    "preflight_timer_and_actor_verified": preflightTimerRan && preflightActorRan,
                                    "recording_device_isolation": "existing --uitesting Keychain bypass",
                                    "isolation": "in-memory SwiftData; unique defaults; no-op notification/widget services",
                                    "limitations": "No SwiftUI, shader, native scene, widgets or CloudKit; supplemental only"]
        print(String(data: try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]), encoding: .utf8)!)
    }
}

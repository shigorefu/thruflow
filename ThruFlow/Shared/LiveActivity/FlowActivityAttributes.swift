#if os(iOS)
import ActivityKit
import Foundation

nonisolated struct FlowActivityAttributes: ActivityAttributes {
    nonisolated struct ContentState: Codable, Hashable, Sendable {
        var taskEmoji: String
        var taskTitle: String
        var areaEmoji: String
        var areaName: String
        var areaColorHex: String
        var modeRawValue: String
        var modeName: String
        var status: FlowLiveActivityStatus
        var timerKind: FlowLiveActivityTimerKind
        var timerStartedAt: Date
        var plannedEndAt: Date
        var remainingSeconds: Int
        var progress: Double
        var updatedAt: Date
        var updateVersion: UUID? = nil
        var isBoundaryUpdate: Bool? = nil

        var runtime: FlowActivityRuntimeStamp? = nil
        var isRemoteModeUpdate: Bool? = nil

        enum CodingKeys: String, CodingKey {
            case taskEmoji
            case taskTitle
            case areaEmoji = "directionEmoji"
            case areaName = "directionName"
            case areaColorHex = "directionColorHex"
            case modeRawValue
            case modeName
            case status
            case timerKind
            case timerStartedAt
            case plannedEndAt
            case remainingSeconds
            case progress
            case updatedAt
            case updateVersion
            case isBoundaryUpdate
            case runtime
            case isRemoteModeUpdate
        }

        var timerRange: ClosedRange<Date> {
            timerStartedAt...max(timerStartedAt.addingTimeInterval(1), plannedEndAt)
        }

        var overtimeRange: ClosedRange<Date> {
            plannedEndAt...plannedEndAt.addingTimeInterval(24 * 60 * 60)
        }

        var isPaused: Bool {
            status == .paused
        }

        var progressCountsDown: Bool {
            FlowLiveActivityProgressSurface.standard.countsDown(timerKind: timerKind)
        }

        var minimalProgressCountsDown: Bool {
            FlowLiveActivityProgressSurface.minimal.countsDown(timerKind: timerKind)
        }

        var presentationEmoji: String {
            FlowLiveActivityPresentation.emoji(
                taskEmoji: taskEmoji,
                timerKind: timerKind
            )
        }

        var presentationTitle: String {
            FlowLiveActivityPresentation.title(
                taskTitle: taskTitle,
                timerKind: timerKind
            )
        }

        var presentationAreaName: String {
            FlowLiveActivityPresentation.areaName(
                areaName,
                timerKind: timerKind
            )
        }

        var statusTitle: String {
            switch status {
            case .focus:
                String(localized: "集中")
            case .breakTime:
                String(localized: "休憩")
            case .paused:
                String(localized: "一時停止中のFlow")
            }
        }
    }

    var sessionID: UUID
}

extension FlowLiveActivityContent {
    var activityContentState: FlowActivityAttributes.ContentState {
        FlowActivityAttributes.ContentState(
            taskEmoji: taskEmoji,
            taskTitle: taskTitle,
            areaEmoji: areaEmoji,
            areaName: areaName,
            areaColorHex: areaColorHex,
            modeRawValue: modeRawValue,
            modeName: modeName,
            status: status,
            timerKind: timerKind,
            timerStartedAt: timerStartedAt,
            plannedEndAt: plannedEndAt,
            remainingSeconds: remainingSeconds,
            progress: progress,
            updatedAt: updatedAt,
            runtime: runtime
        )
    }
}

/// Local presentation data stays in the App Group. The server receives only timer metadata.
nonisolated struct FlowActivityPresentationSnapshot: Codable, Equatable {
    let sessionID: UUID
    let state: FlowActivityAttributes.ContentState
}

nonisolated struct FlowActivityPresentationSnapshotStore {
    private static let key = "flow.liveActivity.presentation.v1"
    private let defaults: UserDefaults?

    init(defaults: UserDefaults? = UserDefaults(suiteName: FlowTimerWidgetSnapshotStore.appGroupIdentifier)) {
        self.defaults = defaults
    }

    func save(sessionID: UUID, state: FlowActivityAttributes.ContentState) {
        let snapshot = FlowActivityPresentationSnapshot(sessionID: sessionID, state: state)
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults?.set(data, forKey: Self.key)
    }

    func load() -> FlowActivityPresentationSnapshot? {
        guard let data = defaults?.data(forKey: Self.key) else { return nil }
        return try? JSONDecoder().decode(FlowActivityPresentationSnapshot.self, from: data)
    }

    func clear() {
        defaults?.removeObject(forKey: Self.key)
    }
}

extension FlowActivityAttributes.ContentState {
    func resolvingLocalPresentation(
        sessionID: UUID,
        isStale: Bool,
        now: Date = .now,
        snapshot: FlowActivityPresentationSnapshot? = FlowActivityPresentationSnapshotStore().load()
    ) -> Self {
        guard let snapshot, snapshot.sessionID == sessionID else {
            guard isBoundaryUpdate == true || isRemoteModeUpdate == true else { return self }
            var fallback = self
            fallback.taskEmoji = timerKind == .breakTime ? "☕️" : "🎯"
            fallback.taskTitle = statusTitle
            fallback.areaEmoji = fallback.taskEmoji
            fallback.areaName = ""
            return fallback
        }
        let local = snapshot.state
        var resolved: Self
        if isRemoteModeUpdate == true {
            // The registration UUID changes on a local edit or token rotation.
            guard runtime?.canUpdate(local.runtime, registration: updateVersion, localRegistration: local.updateVersion) == true else { return local }
            resolved = self
            resolved.taskTitle = local.taskTitle
            resolved.taskEmoji = local.taskEmoji
            resolved.areaName = local.areaName
            resolved.areaEmoji = local.areaEmoji
            resolved.areaColorHex = local.areaColorHex
        } else {
            resolved = isBoundaryUpdate == true || local.updatedAt > updatedAt ? local : self
        }
        if FlowLiveActivityBoundaryPolicy.showsOvertime(
            sourceVersion: updateVersion, localVersion: resolved.updateVersion,
            isBoundaryUpdate: isBoundaryUpdate == true, isStale: isStale,
            status: resolved.status, timerKind: resolved.timerKind,
            modeRawValue: resolved.modeRawValue, plannedEndAt: resolved.plannedEndAt, now: now
        ) {
            resolved.remainingSeconds = min(-1, -Int(now.timeIntervalSince(resolved.plannedEndAt)))
        }
        return resolved
    }
}
#endif

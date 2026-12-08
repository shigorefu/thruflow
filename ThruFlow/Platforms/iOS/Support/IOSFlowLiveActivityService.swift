#if os(iOS)
import ActivityKit
import Combine
import Foundation
import OSLog
import WidgetKit

@MainActor
final class IOSFlowLiveActivityService: LiveActivityService {
    private let timerWidgetSnapshots = FlowTimerWidgetSnapshotStore()
    private let presentationSnapshots = FlowActivityPresentationSnapshotStore()
    private var currentContent: FlowLiveActivityContent?
    private var updateVersion = UUID()
    private var currentActivityID: String?
    private var pushToken: Data?
    private var pushTokenTask: Task<Void, Never>?
    private var activityStateTask: Task<Void, Never>?
    private var preferenceObserver: AnyCancellable?
    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.shigorefu.thruflow",
        category: "LiveActivity"
    )

    init() {
        preferenceObserver = NotificationCenter.default.publisher(for: .notificationRemotePreferenceChanged)
            .sink { [weak self] _ in
                Task { @MainActor in self?.synchronizeRemoteBoundary() }
            }
    }

    deinit {
        pushTokenTask?.cancel()
        activityStateTask?.cancel()
    }

    func start(content: FlowLiveActivityContent) {
        publish(content)
    }

    func update(content: FlowLiveActivityContent) {
        publish(content)
    }

    private func publish(_ local: FlowLiveActivityContent) {
        let existing = activity(for: local.sessionID)
        let content = newestPresentation(for: local, activity: existing)
        publishTimerWidget(content)

        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            endLiveActivities()
            return
        }

        let changesActivity = currentActivityID != nil && existing?.id != currentActivityID
        if changesActivity || currentContent?.hasSamePresentationIdentity(as: content) != true {
            updateVersion = UUID()
        }
        currentContent = content
        let publication = activityContent(for: content)
        // The extension can receive a boundary push immediately after request/update.
        presentationSnapshots.save(sessionID: content.sessionID, state: publication.state)

        if let existing {
            observe(existing)
            Task { await existing.update(publication) }
        } else {
            endActivities(except: content.sessionID)
            do {
                let activity = try Activity<FlowActivityAttributes>.request(
                    attributes: FlowActivityAttributes(sessionID: content.sessionID),
                    content: publication,
                    pushType: .token
                )
                observe(activity)
            } catch {
                clearObservation()
                logger.error("Unable to start Flow Live Activity: \(error.localizedDescription, privacy: .public)")
            }
        }
        synchronizeRemoteBoundary()
    }

    /// ActivityKit can receive the Mac change while CloudKit has yet to import it.
    /// Reuse just its timer projection; labels and durable session state stay local.
    private func newestPresentation(for local: FlowLiveActivityContent,
                                    activity: Activity<FlowActivityAttributes>?) -> FlowLiveActivityContent {
        guard let activity, let baseline = local.runtime else { return local }
        var result = local
        if let remembered = currentContent, remembered.sessionID == local.sessionID,
           let runtime = remembered.runtime, runtime > baseline {
            result = remembered
        }
        let remote = activity.content.state
        guard remote.isRemoteModeUpdate == true, let stamp = remote.runtime,
              let current = result.runtime, stamp > current,
              let presentation = presentationSnapshots.load(), presentation.sessionID == local.sessionID,
              stamp.canUpdate(presentation.state.runtime, registration: remote.updateVersion,
                              localRegistration: presentation.state.updateVersion),
              let mode = FlowMode.persistedMode(rawValue: remote.modeRawValue) else { return result }
        result.modeRawValue = mode.rawValue
        result.modeName = mode.displayName
        result.timerKind = remote.timerKind
        result.status = remote.status
        result.timerStartedAt = remote.timerStartedAt
        result.plannedEndAt = remote.plannedEndAt
        result.remainingSeconds = remote.remainingSeconds
        result.progress = remote.progress
        result.runtime = stamp
        return result
    }

    private func observe(_ activity: Activity<FlowActivityAttributes>) {
        guard currentActivityID != activity.id else { return }
        clearObservation()
        currentActivityID = activity.id
        pushToken = activity.pushToken
        pushTokenTask = Task { [weak self] in
            for await token in activity.pushTokenUpdates {
                guard let self, !Task.isCancelled, self.currentActivityID == activity.id else { return }
                guard self.pushToken != token else { continue }
                let isRotation = self.pushToken != nil
                self.pushToken = token
                if isRotation, let content = self.currentContent {
                    self.updateVersion = UUID()
                    let publication = self.activityContent(for: content)
                    self.presentationSnapshots.save(sessionID: content.sessionID, state: publication.state)
                    await activity.update(publication)
                }
                self.synchronizeRemoteBoundary()
            }
        }
        activityStateTask = Task { [weak self] in
            for await state in activity.activityStateUpdates {
                guard let self, !Task.isCancelled, self.currentActivityID == activity.id else { return }
                if state == .ended || state == .dismissed {
                    self.clearObservation()
                    self.currentContent = nil
                    self.presentationSnapshots.clear()
                    NotificationDeliveryRuntime.shared.setLiveActivityBoundary(nil)
                    return
                }
            }
        }
    }

    private func clearObservation() {
        pushTokenTask?.cancel()
        pushTokenTask = nil
        activityStateTask?.cancel()
        activityStateTask = nil
        currentActivityID = nil
        pushToken = nil
    }

    private func synchronizeRemoteBoundary() {
        guard NotificationDeliveryRuntime.isRemoteEnabled,
              let content = currentContent,
              let activityID = currentActivityID, let pushToken,
              let environment = Bundle.main.object(forInfoDictionaryKey: "ThruFlowPushEnvironment") as? String,
              environment == "sandbox" || environment == "production" else {
            NotificationDeliveryRuntime.shared.setLiveActivityBoundary(nil)
            return
        }
        NotificationDeliveryRuntime.shared.setLiveActivityBoundary(RemoteLiveActivityBoundaryEvent(
            activityID: activityID,
            token: pushToken.map { String(format: "%02x", $0) }.joined(),
            environment: environment,
            sessionID: content.sessionID,
            version: updateVersion,
            modeRawValue: content.modeRawValue,
            status: content.status.rawValue,
            timerKind: content.timerKind.rawValue,
            timerStartedAt: content.timerStartedAt,
            plannedEndAt: content.plannedEndAt,
            runtime: content.runtime,
            remainingSeconds: content.remainingSeconds,
            progress: content.progress
        ))
    }

    func end() {
        timerWidgetSnapshots.clear()
        WidgetCenter.shared.reloadTimelines(ofKind: FlowTimerWidgetSnapshotStore.widgetKind)
        endLiveActivities()
    }

    private func endLiveActivities() {
        clearObservation()
        currentContent = nil
        presentationSnapshots.clear()
        NotificationDeliveryRuntime.shared.setLiveActivityBoundary(nil)
        let activities = Activity<FlowActivityAttributes>.activities
        guard !activities.isEmpty else { return }

        Task {
            for activity in activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    private func publishTimerWidget(_ content: FlowLiveActivityContent) {
        timerWidgetSnapshots.save(content.timerWidgetSnapshot)
        WidgetCenter.shared.reloadTimelines(ofKind: FlowTimerWidgetSnapshotStore.widgetKind)
    }

    private func activity(for sessionID: UUID) -> Activity<FlowActivityAttributes>? {
        Activity<FlowActivityAttributes>.activities.first {
            $0.attributes.sessionID == sessionID
        }
    }

    private func endActivities(except sessionID: UUID) {
        let staleActivities = Activity<FlowActivityAttributes>.activities.filter {
            $0.attributes.sessionID != sessionID
        }
        guard !staleActivities.isEmpty else { return }

        Task {
            for activity in staleActivities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    private func activityContent(for content: FlowLiveActivityContent) -> ActivityContent<FlowActivityAttributes.ContentState> {
        var state = content.activityContentState
        state.updateVersion = updateVersion
        return ActivityContent(
            state: state,
            staleDate: content.supportsRemoteBoundary ? content.plannedEndAt.addingTimeInterval(1) : nil,
            relevanceScore: 100
        )
    }
}
#endif

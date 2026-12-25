import os
import CloudKit
import Foundation
import Combine
import LocalAuthentication
import Security
import UserNotifications

extension Notification.Name {
    static let notificationRegistrationRetry = Notification.Name("ThruFlow.notificationRegistrationRetry")
}

/// Local transport state only; no SwiftData/CloudKit schema or user identity.
nonisolated struct RemoteNotificationEvent: Codable, Equatable, Sendable {
    let identifier: String
    let version: String
    let fireAt: TimeInterval
    let title: String
    let body: String
    let badge: Int
    var systemIdentifier: String {
        identifier.hasPrefix("task.reminder.") ? identifier + ".delivery." + version : identifier
    }

    func localRequest() -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.badge = badge as NSNumber
        content.userInfo = ["local_identifier": systemIdentifier, "logical_identifier": identifier,
                            "event_version": version, "original_fire_at": fireAt,
                            "fallback_fire_at": fireAt]
        if identifier.hasPrefix("task.reminder.") { content.userInfo["taskReminderDate"] = fireAt }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        var components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second],
            from: Date(timeIntervalSince1970: fireAt))
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        return UNNotificationRequest(identifier: systemIdentifier, content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false))
    }

    /// Never export user-authored Task text. Remote Task alerts contain only fixed app copy.
    var publicPayload: RemoteNotificationEvent {
        RemoteNotificationEvent(identifier: systemIdentifier, version: version, fireAt: fireAt,
                                title: title, body: "", badge: badge)
    }
}

nonisolated struct FlowAlertBinding: Codable, Equatable, Sendable {
    let sessionID: UUID
    let runtime: FlowActivityRuntimeStamp
    // Only populated on the wire. The capability never enters UserDefaults.
    var channel: String?
}

nonisolated struct RemoteNotificationSnapshot: Codable, Equatable, Sendable {
    var revision: Int64 = 0
    var events: [RemoteNotificationEvent] = []
    var flow: FlowAlertBinding?
    var endedFlows: [FlowAlertBinding]?
    var tasks: [TaskAlertBinding]?
    // Local-only state. A fresh snapshot is constructed for each upload.
    var taskChanges: [UUID: TaskAlertChange]?
}

@MainActor
protocol RemoteNotificationTransport {
    func enroll(token: String, environment: String) async throws -> RemoteNotificationEnrollment
    func replace(_ snapshot: RemoteNotificationSnapshot) async throws -> Bool
    func replaceLiveActivityBoundary(_ snapshot: RemoteLiveActivityBoundarySnapshot) async throws -> Bool
    func publishFlowMode(_ mode: RemoteFlowMode) async throws -> Bool
    func revoke() async throws
    func cancelPendingRequests()
    func renewed() throws -> any RemoteNotificationTransport
}

extension Notification.Name {
    static let notificationRemotePreferenceChanged = Notification.Name("notification.remote.preferenceChanged")
}

nonisolated struct RemoteNotificationEnrollment: Decodable, Sendable {
    let ready: Bool
    let revision: Int64
    let liveActivityReady: Bool
    let liveActivityRevision: Int64
    let liveActivitySupported: Bool
    let flowModeSupported: Bool
    let serverAuthoritySupported: Bool
    let flowAlertsSupported: Bool

    init(ready: Bool, revision: Int64, liveActivityReady: Bool = false, liveActivityRevision: Int64 = 0,
         liveActivitySupported: Bool = false, flowModeSupported: Bool = false, flowAlertsSupported: Bool = false,
         serverAuthoritySupported: Bool = false) {
        self.ready = ready
        self.revision = revision
        self.liveActivityReady = liveActivityReady
        self.liveActivityRevision = liveActivityRevision
        self.liveActivitySupported = liveActivitySupported
        self.flowModeSupported = flowModeSupported
        self.serverAuthoritySupported = serverAuthoritySupported
        self.flowAlertsSupported = flowAlertsSupported
    }

    private enum CodingKeys: String, CodingKey {
        case serverAuthoritySupported
        case ready, revision, liveActivityReady, liveActivityRevision, liveActivitySupported, flowModeSupported, flowAlertsSupported
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        ready = try values.decode(Bool.self, forKey: .ready)
        revision = try values.decode(Int64.self, forKey: .revision)
        // An older alert-only provider remains fully usable without probing a missing endpoint.
        liveActivityReady = try values.decodeIfPresent(Bool.self, forKey: .liveActivityReady) ?? false
        liveActivityRevision = try values.decodeIfPresent(Int64.self, forKey: .liveActivityRevision) ?? 0
        serverAuthoritySupported = try values.decodeIfPresent(Bool.self, forKey: .serverAuthoritySupported) ?? false
        flowAlertsSupported = try values.decodeIfPresent(Bool.self, forKey: .flowAlertsSupported) ?? false
        flowModeSupported = try values.decodeIfPresent(Bool.self, forKey: .flowModeSupported) ?? false
        liveActivitySupported = try values.decodeIfPresent(Bool.self, forKey: .liveActivitySupported) ?? false
    }
}

@MainActor
protocol NotificationDeliveryCenter {
    func pending() async -> [UNNotificationRequest]
    func delivered() async -> [UNNotificationRequest]
    func add(_ request: UNNotificationRequest) async throws
    func removePending(_ identifiers: [String])
    func removeDelivered(_ identifiers: [String])
}

@MainActor
private final class SystemNotificationDeliveryCenter: NotificationDeliveryCenter {
    private let center = UNUserNotificationCenter.current()
    func pending() async -> [UNNotificationRequest] { await center.pendingNotificationRequests() }
    func delivered() async -> [UNNotificationRequest] { await center.deliveredNotifications().map(\.request) }
    func add(_ request: UNNotificationRequest) async throws {
        let signposter = FlowPerformanceSignposts.signposter
        let interval = signposter.beginInterval("FlowNotificationSystemAdd", id: signposter.makeSignpostID())
        defer { signposter.endInterval("FlowNotificationSystemAdd", interval) }
        try await center.add(request)
    }
    func removePending(_ identifiers: [String]) { center.removePendingNotificationRequests(withIdentifiers: identifiers) }
    func removeDelivered(_ identifiers: [String]) { center.removeDeliveredNotifications(withIdentifiers: identifiers) }
}

/// One delivery owner per device. Remote schedules survive offline periods
/// without creating a second deadline in the local notification center.
@MainActor
final class NotificationDeliveryRuntime: ObservableObject {
    static let shared = NotificationDeliveryRuntime()
    private static let stateKey = "notifications.remote.snapshot.v1"
    private static let logger = Logger(subsystem: "com.shigorefu.thruflow", category: "NotificationDelivery")
    private static let liveActivityRevisionKey = "notifications.remote.liveActivityRevision.v1"
    private static let preferenceKey = "notification.remote.enabled"
    private static let unconfirmedKey = "notification.remote.revocationUnconfirmed"
    private static let pendingRevocationsKey = "notification.remote.pendingRevocations"
    private var pendingRevocations: Int
    static var isRemoteEnabled: Bool {
        isEnabled && (UserDefaults.standard.object(forKey: preferenceKey) as? Bool ?? true)
    }
    @Published private(set) var remoteEnabled: Bool
    @Published private(set) var revocationUnconfirmed: Bool
    private var generation = 0
    private var revocations: [Task<Void, Never>] = []
    static var isEnabled: Bool {
#if os(watchOS)
        false
#else
        !AppModelContainerFactory.usesDemoData &&
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil &&
        !ProcessInfo.processInfo.arguments.contains("--uitesting") &&
        !ProcessInfo.processInfo.arguments.contains("--screenshot-mode") && endpoint != nil
#endif
    }
    private static var endpoint: URL? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "ThruFlowPushEndpoint") as? String,
              let url = URL(string: value), url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return nil }
        return url
    }

    private let center: any NotificationDeliveryCenter
    private let defaults: UserDefaults
    private let enabled: @MainActor () -> Bool
    private let now: () -> Date
    private let systemHooks: Bool
    private let supportsLiveActivities: Bool
    private var transport: (any RemoteNotificationTransport)?
    private var retiredTransport: (any RemoteNotificationTransport)?
    private var snapshot: RemoteNotificationSnapshot
    private var liveActivitySnapshot: RemoteLiveActivityBoundarySnapshot
    private var pendingMode: RemoteFlowMode? {
        didSet { if pendingMode == nil { pendingModeIsCurrent = nil } }
    }
    private var pendingModeIsCurrent: (@MainActor () -> Bool)?
    private var channel: (sessionID: UUID, value: String)?
    private var channelTask: Task<Void, Never>?
    private var resolvingSession: UUID?
    private var accountObserver: AnyCancellable?
    private var accountGeneration = 0
    private let resolveBatch: @MainActor ([UUID], [UUID]) async throws -> NotificationChannels
    private let resolveChannel: @MainActor (UUID) async throws -> String
    private let allowsChannel: @MainActor () -> Bool
    private var liveActivityNeedsSync = true
    private var receipts: [String: String] = [:]
    private var presentedVersions = Set<String>()
    private var receiptOrder: [String] = []
    private var presentationOrder: [String] = []
    private var started = false
    private var registered = false
    private var token: String?
    private var environment: String?
    private var needsSync = false
    private var synchronization: Task<Void, Never>?
    private var retryTask: Task<Void, Never>?
    private(set) var retryDeadline: Date?
    private var operations: [@MainActor () async -> Void] = []
    private var localWorker: Task<Void, Never>?
    private var presentationDelegate: RemoteNotificationPresentationDelegate?

    init(center: (any NotificationDeliveryCenter)? = nil, defaults: UserDefaults = .standard,
         transport: (any RemoteNotificationTransport)? = nil,
         enabled: @escaping @MainActor () -> Bool = { NotificationDeliveryRuntime.isEnabled },
         now: @escaping () -> Date = { .now }, systemHooks: Bool = true,
         supportsLiveActivities: Bool? = nil,
         resolveBatch: @escaping @MainActor ([UUID], [UUID]) async throws -> NotificationChannels = FlowModeChannel.resolveBatch,
         resolveChannel: @escaping @MainActor (UUID) async throws -> String = FlowModeChannel.resolve(sessionID:),
         allowsChannel: @escaping @MainActor () -> Bool = { AppModelContainerFactory.usesCloudKitForCurrentProcess }) {
        self.resolveBatch = resolveBatch
        self.resolveChannel = resolveChannel
        self.allowsChannel = allowsChannel
        self.center = center ?? SystemNotificationDeliveryCenter()
        self.defaults = defaults
        self.transport = transport
        self.enabled = enabled
        self.now = now
        self.systemHooks = systemHooks
#if os(iOS)
        self.supportsLiveActivities = supportsLiveActivities ?? true
#else
        self.supportsLiveActivities = supportsLiveActivities ?? false
#endif
        remoteEnabled = defaults.object(forKey: Self.preferenceKey) as? Bool ?? true
        pendingRevocations = max(defaults.integer(forKey: Self.pendingRevocationsKey), defaults.bool(forKey: Self.unconfirmedKey) ? 1 : 0)
        revocationUnconfirmed = pendingRevocations > 0
        snapshot = defaults.data(forKey: Self.stateKey).flatMap {
            try? JSONDecoder().decode(RemoteNotificationSnapshot.self, from: $0)
        } ?? RemoteNotificationSnapshot(revision: Int64(now().timeIntervalSince1970 * 1_000))

        let previousRevision = (defaults.object(forKey: Self.liveActivityRevisionKey) as? NSNumber)?.int64Value ?? 0
        liveActivitySnapshot = RemoteLiveActivityBoundarySnapshot(
            revision: max(previousRevision < Int64.max ? previousRevision + 1 : previousRevision,
                          Int64(now().timeIntervalSince1970 * 1_000)),
            event: nil
        )
        // Push tokens are not restored from disk. Relaunch cancels the old lane until
        // the ActivityKit adapter validates its live Activity and republishes its token.
    }

    func start() {
        guard enabled(), !started else { return }
        started = true
        if remoteEnabled, transport == nil, let endpoint = Self.endpoint {
            transport = try? HTTPRemoteNotificationTransport(endpoint: endpoint)
        }
        defaults.removeObject(forKey: "notifications.remote.deferred.v1")
        if remoteEnabled {
            removeLegacyLocalRequests()
        } else {
            for event in snapshot.events where event.fireAt > now().timeIntervalSince1970 {
                queueAdd(event.localRequest(), event: event)
            }
        }
        if systemHooks {
            accountObserver = NotificationCenter.default.publisher(for: .CKAccountChanged).sink { [weak self] _ in
                Task { @MainActor in self?.cloudAccountChanged() }
            }
            UserDefaults(suiteName: "group.com.shigorefu.thruflow.beta200")?.set(remoteEnabled, forKey: Self.preferenceKey)
            let delegate = RemoteNotificationPresentationDelegate(runtime: self)
            presentationDelegate = delegate
            UNUserNotificationCenter.current().delegate = delegate
        }
        Task { [weak self] in await self?.reconcileDeliveredNotifications() }
    }

    /// Stops scheduling immediately. The single explicit revocation request is
    /// the only network operation allowed after switching off; it is never retried.
    func setRemoteEnabled(_ value: Bool) {
        guard enabled() else { return }
        defaults.set(value, forKey: Self.preferenceKey)
        guard remoteEnabled != value else { return }
        remoteEnabled = value
        acknowledgedTaskCancellations.removeAll()
        generation += 1
        pendingMode = nil
        clearChannel()
        synchronization?.cancel()
        synchronization = nil
        needsSync = false
        retryTask?.cancel()
        retryTask = nil
        retryDeadline = nil
        registered = false
        token = nil
        environment = nil
        clearLiveActivityBoundaryForPreferenceChange()
        if systemHooks {
            UserDefaults(suiteName: "group.com.shigorefu.thruflow.beta200")?.set(value, forKey: Self.preferenceKey)
        }
        let previous = transport ?? retiredTransport
        previous?.cancelPendingRequests()
        if value {
            if let previous { transport = try? previous.renewed() }
            else if let endpoint = Self.endpoint {
                transport = try? HTTPRemoteNotificationTransport(endpoint: endpoint, rotateIdentity: true)
            }
            if started { removeLegacyLocalRequests() }
            start()
        } else {
            restoreLocalDeadlines()
            let existing: (any RemoteNotificationTransport)?
            if let previous { existing = previous }
            else if let endpoint = Self.endpoint {
                existing = try? HTTPRemoteNotificationTransport(endpoint: endpoint, existingIdentityOnly: true)
            } else { existing = nil }
            transport = nil
            retiredTransport = existing
            if let existing {
                pendingRevocations += 1
                setRevocationUnconfirmed(true)
                let revocation = Task { [weak self] in
                    do {
                        try await existing.revoke()
                        guard let self else { return }
                        self.pendingRevocations = max(0, self.pendingRevocations - 1)
                        self.setRevocationUnconfirmed(self.pendingRevocations > 0)
                    } catch {
                        // Persist an honest warning; staying off never triggers retries.
                    }
                }
                revocations.append(revocation)
            }
        }
        NotificationCenter.default.post(name: .notificationRemotePreferenceChanged, object: nil)
    }

    private func setRevocationUnconfirmed(_ value: Bool) {
        revocationUnconfirmed = value
        defaults.set(value, forKey: Self.unconfirmedKey)
        defaults.set(pendingRevocations, forKey: Self.pendingRevocationsKey)
    }

    private func scheduleRetry() {
        guard enabled(), remoteEnabled, started else { return }
        retryDeadline = now().addingTimeInterval(60)
        guard systemHooks, retryTask == nil else { return }
        retryTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(60)) }
            catch { return }
            guard let self, !Task.isCancelled else { return }
            self.retryTask = nil
            self.retryDeadline = nil
            if !self.registered {
                NotificationCenter.default.post(name: .notificationRegistrationRetry, object: nil)
            } else {
                self.scheduleSynchronization()
            }
        }
    }

    private func removeLegacyLocalRequests() {
        // Serialize with any in-flight local add, including a rapid off/on toggle.
        enqueue { [center] in
            let ids = await center.pending().map(\.identifier).filter { Self.owns($0) }
            if !ids.isEmpty { center.removePending(ids) }
        }
    }

    private func restoreLocalDeadlines() {
        let previous = snapshot.events
        snapshot.events = previous.filter { $0.fireAt > now().timeIntervalSince1970 }.map { event in
            RemoteNotificationEvent(identifier: event.identifier, version: UUID().uuidString,
                fireAt: event.fireAt, title: event.title, body: event.body, badge: event.badge)
        }
        enqueue { [center] in center.removePending(previous.map(\.systemIdentifier)) }
        for event in snapshot.events { queueAdd(event.localRequest(), event: event) }
        persist()
    }

    func registerDeviceToken(_ data: Data, environment: String) {
        guard enabled(), remoteEnabled, ["sandbox", "production"].contains(environment), !data.isEmpty else { return }
        start()
        token = data.map { String(format: "%02x", $0) }.joined()
        self.environment = environment
        registered = true
        scheduleSynchronization()
    }

    private func cloudAccountChanged() {
        accountGeneration += 1
        acknowledgedTaskCancellations.removeAll()
        snapshot.endedFlows = nil
        snapshot.taskChanges = nil
        persist()
        clearFlowAlertBinding()
        pendingMode = nil
        clearChannel()
        setLiveActivityBoundary(nil)
    }

    var scheduledTaskEvents: [RemoteNotificationEvent] {
        snapshot.events.filter { $0.identifier.hasPrefix("task.reminder.") }
    }

    private var acknowledgedTaskCancellations: [UUID: Date] = [:]

    func updateTaskReminderStates(_ states: [UUID: Date], active: Set<UUID>) {
        guard enabled(), remoteEnabled, allowsChannel() else { return }
        let timestamp = now().timeIntervalSince1970
        let retrying = Set(scheduledTaskEvents.compactMap { event in
            event.fireAt <= timestamp && event.fireAt + 25 > timestamp
                ? TaskReminderRequest.taskID(for: event.identifier) : nil
        })
        var changes = (snapshot.taskChanges ?? [:]).filter {
            !$0.value.active || states[$0.key] != nil || retrying.contains($0.key)
        }
        acknowledgedTaskCancellations = acknowledgedTaskCancellations.filter {
            !active.contains($0.key) && states[$0.key] == $0.value
        }
        for (id, date) in states {
            if acknowledgedTaskCancellations[id] == date { continue }
            if let previous = changes[id], previous.updatedAt > date { continue }
            changes[id] = TaskAlertChange(updatedAt: date, active: active.contains(id))
        }
        let cancelled = Set(changes.compactMap { id, change in
            change.active ? nil : "task.reminder.\(id.uuidString)"
        })
        let stale = scheduledTaskEvents.map(\.identifier).filter { cancelled.contains($0) }
        guard !stale.isEmpty || changes != (snapshot.taskChanges ?? [:]) else { return }
        snapshot.taskChanges = changes
        if stale.isEmpty { changed() } else { removePending(stale) }
    }

    func endFlowAlerts(sessionID: UUID, runtime: FlowActivityRuntimeStamp) {
        guard enabled(), remoteEnabled, allowsChannel() else { return }
        if snapshot.flow?.sessionID == sessionID { snapshot.flow = nil }
        if pendingMode?.sessionID == sessionID { pendingMode = nil }
        var finished = snapshot.endedFlows ?? []
        finished.removeAll { $0.sessionID == sessionID }
        finished.append(FlowAlertBinding(sessionID: sessionID, runtime: runtime))
        snapshot.endedFlows = finished
        changed()
    }

    func bindFlowAlerts(sessionID: UUID, runtime: FlowActivityRuntimeStamp) {
        guard enabled(), allowsChannel() else { return }
        let binding = FlowAlertBinding(sessionID: sessionID, runtime: runtime)
        guard snapshot.flow != binding else { return }
        snapshot.flow = binding
        changed()
    }

    func clearFlowAlertBinding() {
        guard snapshot.flow != nil else { return }
        snapshot.flow = nil
        changed()
    }

    func publishFlowMode(_ content: FlowLiveActivityContent,
                         isCurrent: @escaping @MainActor () -> Bool = { true }) {
        guard enabled(), remoteEnabled, allowsChannel(), let mode = RemoteFlowMode(content) else { return }
        if let pendingMode, pendingMode.sessionID == mode.sessionID, pendingMode.runtime >= mode.runtime { return }
        pendingMode = mode
        pendingModeIsCurrent = isCurrent
        start()
        scheduleSynchronization()
    }

    private func clearChannel() {
        channelTask?.cancel()
        channelTask = nil
        resolvingSession = nil
        channel = nil
    }

    // Keychain and CloudKit can be temporarily unavailable. Resolve independently so
    // ordinary alerts and the original on-device overtime registration can proceed.
    private func sessionChannel(_ id: UUID) -> String? {
        if let channel, channel.sessionID == id { return channel.value }
        guard resolvingSession != id else { return nil }
        clearChannel()
        resolvingSession = id
        let account = accountGeneration
        let preference = generation
        channelTask = Task { [weak self, resolveChannel] in
            let value = try? await resolveChannel(id)
            guard let self, !Task.isCancelled, self.accountGeneration == account,
                  self.generation == preference, self.remoteEnabled, self.resolvingSession == id else { return }
            self.channelTask = nil
            self.resolvingSession = nil
            guard self.pendingMode?.sessionID == id || self.liveActivitySnapshot.event?.sessionID == id || self.snapshot.flow?.sessionID == id else { return }
            guard let value else { self.scheduleRetry(); return }
            self.channel = (id, value)
            if self.liveActivitySnapshot.event?.sessionID == id {
                self.liveActivityChanged()
            } else {
                self.scheduleSynchronization()
            }
        }
        return nil
    }

    /// Replaces only the ActivityKit lane. Its immutable version belongs to the iOS
    /// adapter's matching local presentation snapshot, including token rotations.
    func setLiveActivityBoundary(_ event: RemoteLiveActivityBoundaryEvent?) {
        guard supportsLiveActivities, enabled(), remoteEnabled else { return }
        var event = event
        if let value = event, value.runtime != nil, !allowsChannel() { event = value.legacyBoundary(at: now()) }
        if let previous = liveActivitySnapshot.event, var next = event, next.runtime != nil {
            // A clock refresh alone must not enqueue an upload or rotate the registration.
            next.remainingSeconds = previous.remainingSeconds
            next.progress = previous.progress
            if next == previous { return }
        }
        guard liveActivitySnapshot.event != event else { return }
        start()
        liveActivitySnapshot.event = event
        liveActivityChanged()
    }

    private func liveActivityChanged() {
        liveActivitySnapshot.revision = max(
            liveActivitySnapshot.revision < Int64.max ? liveActivitySnapshot.revision + 1 : Int64.max,
            Int64(now().timeIntervalSince1970 * 1_000)
        )
        liveActivityNeedsSync = true
        persistLiveActivityRevision()
        scheduleSynchronization()
    }

    private func clearLiveActivityBoundaryForPreferenceChange() {
        guard supportsLiveActivities else { return }
        liveActivitySnapshot.event = nil
        liveActivityChanged()
    }

    private func persistLiveActivityRevision() {
        defaults.set(liveActivitySnapshot.revision, forKey: Self.liveActivityRevisionKey)
    }

    func registrationFailed() {
        retryTask?.cancel()
        retryTask = nil
        retryDeadline = nil
        registered = false
        token = nil
        Self.logger.error("APNs registration failed. Server schedule retained.")
        scheduleRetry()
    }

    /// One queue owns all local adds/removals, including asynchronous ACK changes.
    func add(_ request: UNNotificationRequest, completion: (@Sendable ((any Error)?) -> Void)? = nil) {
        let triggerDate = (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() ??
            (request.trigger as? UNTimeIntervalNotificationTrigger)?.nextTriggerDate()
        guard enabled(), let date = triggerDate, Self.owns(request.identifier) else {
            enqueue { [center] in
                do { try await center.add(request); completion?(nil) } catch { completion?(error) }
            }
            return
        }
        let timestamp = request.content.userInfo["taskReminderDate"] as? Double ?? date.timeIntervalSince1970
        let old = snapshot.events.first { $0.identifier == request.identifier }
        let equivalent = old.map {
            $0.fireAt == timestamp && $0.title == request.content.title && $0.body == request.content.body
        } ?? false
        let event = RemoteNotificationEvent(identifier: request.identifier,
            version: equivalent ? old!.version : UUID().uuidString,
            fireAt: timestamp, title: request.content.title, body: request.content.body,
            badge: request.content.badge?.intValue ?? 0)
        if !equivalent {
            if let old {
                receipts[old.systemIdentifier] = nil
                enqueue { [center] in center.removePending([old.systemIdentifier]) }
            }
            snapshot.events.removeAll { $0.identifier == event.identifier }
            snapshot.events.append(event)
            receipts[event.identifier] = nil
            changed()
        }
        if remoteEnabled {
            completion?(nil)
        } else {
            queueAdd(event.localRequest(), event: event, completion: completion)
        }
    }

    func add(_ request: UNNotificationRequest) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            add(request) { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
    }

    func removePending(_ identifiers: [String]) {
        let ids = Set(identifiers)
        let obsolete = snapshot.events.filter { ids.contains($0.identifier) || ids.contains($0.systemIdentifier) }
        if !obsolete.isEmpty {
            Self.logger.info("Removed scheduled events: \(obsolete.count)")
            snapshot.events.removeAll { ids.contains($0.identifier) || ids.contains($0.systemIdentifier) }
            changed()
        }
        receipts = receipts.filter { id, _ in
            !ids.contains(id) && !ids.contains(id.components(separatedBy: ".delivery.").first ?? id)
        }
        enqueue { [center] in
            let actual = await center.pending().filter {
                ids.contains($0.identifier) || ($0.content.userInfo["logical_identifier"] as? String).map(ids.contains) == true
            }.map(\.identifier)
            center.removePending(Array(Set(actual + identifiers + obsolete.map(\.systemIdentifier))))
        }
    }
    func removeDelivered(_ identifiers: [String]) {
        let ids = Set(identifiers)
        enqueue { [center] in
            let actual = await center.delivered().filter {
                ids.contains($0.identifier) || ($0.content.userInfo["logical_identifier"] as? String).map(ids.contains) == true
            }.map(\.identifier)
            center.removeDelivered(Array(Set(actual + identifiers)))
        }
    }

    @discardableResult
    func receive(userInfo: [AnyHashable: Any]) async -> Bool {
        if let versions = userInfo["cancel_flow_versions"] as? [String] {
            guard enabled(), remoteEnabled, !versions.isEmpty, versions.count <= 4 else { return false }
            // Match immutable transport versions, never a timer prefix or a wall-clock timestamp.
            let obsolete = snapshot.events.filter {
                $0.identifier.hasPrefix("flow.") && versions.contains($0.version)
            }
            guard !obsolete.isEmpty else { return false }
            removePending(obsolete.map(\.identifier))
            await localWorker?.value
            return true
        }
        guard enabled(), remoteEnabled, let id = userInfo["local_identifier"] as? String,
              let version = userInfo["event_version"] as? String else { return false }
        let logicalID = id.components(separatedBy: ".delivery.").first ?? id
        let current = snapshot.events.first { $0.identifier == logicalID }
        if let current, current.version != version { return false }
        if receipts[id] == version { return true }
        // An NSE marker proves arrival, never currentness: completed/cancelled events stay rejected.
        guard let current, current.systemIdentifier == id else { return false }
        Self.logger.info("Received current remote alert")
        receipts[id] = version
        receiptOrder.append(id)
        if receiptOrder.count > 256 { receipts[receiptOrder.removeFirst()] = nil }
        snapshot.events.removeAll { $0.systemIdentifier == id && $0.version == version }
        changed()
        enqueue { [center] in
            if await center.pending().contains(where: { $0.identifier == id &&
                $0.content.userInfo["event_version"] as? String == version }) {
                center.removePending([id])
            }
            let delivered = await center.delivered()
            center.removeDelivered(delivered.filter {
                !($0.trigger is UNPushNotificationTrigger) && $0.identifier == id &&
                $0.content.userInfo["event_version"] as? String == version
            }.map(\.identifier))
        }
        // Native background completion must not allow suspension ahead of the local cancellation.
        await localWorker?.value
        return true
    }

    func shouldPresentRemote(userInfo: [AnyHashable: Any]) async -> Bool {
        guard await receive(userInfo: userInfo), let version = userInfo["event_version"] as? String,
              markPresented(version) else { return false }
        return true
    }
    func shouldPresentLocal(userInfo: [AnyHashable: Any]) -> Bool {
        guard let version = userInfo["event_version"] as? String else { return true }
        guard !remoteEnabled else { return false }
        return markPresented(version)
    }
    private func markPresented(_ version: String) -> Bool {
        guard presentedVersions.insert(version).inserted else { return false }
        presentationOrder.append(version)
        if presentationOrder.count > 256 { presentedVersions.remove(presentationOrder.removeFirst()) }
        return true
    }

    func waitUntilIdle() async {
        repeat {
            await localWorker?.value
            await synchronization?.value
            await channelTask?.value
            let pendingRevocations = revocations
            revocations.removeAll()
            for revocation in pendingRevocations { await revocation.value }
            // Drain follow-up operations, excluding future retries.
        } while localWorker != nil || synchronization != nil || channelTask != nil || !revocations.isEmpty
    }

    private func queueAdd(_ request: UNNotificationRequest, event: RemoteNotificationEvent,
                          completion: (@Sendable ((any Error)?) -> Void)? = nil) {
        let scheduledGeneration = generation
        enqueue { [weak self, center] in
            guard let self, !self.remoteEnabled, self.generation == scheduledGeneration, self.isCurrent(event) else {
                completion?(nil); return
            }
            do {
                try await center.add(request)
                completion?(nil)
            } catch { completion?(error) }
        }
    }
    private func enqueue(_ operation: @escaping @MainActor () async -> Void) {
        operations.append(operation)
        guard localWorker == nil else { return }
        localWorker = Task { [weak self] in
            guard let self else { return }
            while !self.operations.isEmpty { await self.operations.removeFirst()() }
            self.localWorker = nil
        }
    }
    private func isCurrent(_ event: RemoteNotificationEvent) -> Bool {
        snapshot.events.contains { $0.identifier == event.identifier && $0.version == event.version }
    }
    private func hasReceipt(_ version: String) -> Bool {
        guard systemHooks, remoteEnabled else { return false }
        return UserDefaults(suiteName: "group.com.shigorefu.thruflow.beta200")?
            .object(forKey: "notification.receipt.\(version)") != nil
    }
    private func changed() {
        snapshot.revision = max(snapshot.revision + 1, Int64(now().timeIntervalSince1970 * 1_000))
        persist()
        scheduleSynchronization()
    }
    private func persist() {
        if let data = try? JSONEncoder().encode(snapshot) { defaults.set(data, forKey: Self.stateKey) }
    }
    private func scheduleSynchronization() {
        guard enabled(), remoteEnabled, started, registered else { return }
        if transport == nil, systemHooks, let endpoint = Self.endpoint {
            transport = try? HTTPRemoteNotificationTransport(endpoint: endpoint)
        }
        guard transport != nil else { scheduleRetry(); return }
        needsSync = true
        retryTask?.cancel()
        retryTask = nil
        retryDeadline = nil
        guard synchronization == nil else { return }
        let currentGeneration = generation
        synchronization = Task { [weak self] in
            guard let self else { return }
            while self.needsSync && self.generation == currentGeneration && !Task.isCancelled {
                self.needsSync = false
                await self.synchronize(generation: currentGeneration)
            }
            if self.generation == currentGeneration { self.synchronization = nil }
        }
    }
    private func synchronize(generation expectedGeneration: Int) async {
        guard enabled(), remoteEnabled, generation == expectedGeneration, registered, let token, let environment, let transport else { return }
        do {
            let enrollment = try await transport.enroll(token: token, environment: environment)
            guard registered, remoteEnabled, generation == expectedGeneration, !Task.isCancelled else { return }
            if enrollment.ready || enrollment.serverAuthoritySupported {
                await synchronizeAlerts(transport: transport, enrollment: enrollment, generation: expectedGeneration)
            } else {
                scheduleRetry()
            }
            guard registered, remoteEnabled, generation == expectedGeneration, !Task.isCancelled else { return }
            if enrollment.flowModeSupported, let mode = pendingMode {
                do {
                    var sent = mode
                    // Offline commands expire; an old Mac must not revive a past session's timer.
                    if pendingModeIsCurrent?() == true, now().timeIntervalSince(mode.runtime.updatedAt) < 15 * 60 {
                        if let value = sessionChannel(mode.sessionID) {
                            sent.channel = value
                            guard try await transport.publishFlowMode(sent) else { scheduleRetry(); return }
                            if pendingMode == mode { pendingMode = nil }
                        }
                    } else {
                        pendingMode = nil
                    }
                } catch {
                    if generation == expectedGeneration, !Task.isCancelled { scheduleRetry() }
                }
            }
            // Alert acceptance/failure never acknowledges, cancels or blocks this separate lane.
            if supportsLiveActivities {
                if enrollment.liveActivityReady || (enrollment.liveActivitySupported && liveActivitySnapshot.event == nil) {
                    await synchronizeLiveActivityBoundary(transport: transport, enrollment: enrollment, generation: expectedGeneration)
                } else if enrollment.liveActivitySupported && liveActivitySnapshot.event != nil {
                    scheduleRetry()
                }
            }
        } catch {
            if generation == expectedGeneration, !Task.isCancelled { scheduleRetry() }
        }
    }

    private func synchronizeAlerts(transport: any RemoteNotificationTransport,
                                   enrollment: RemoteNotificationEnrollment, generation expectedGeneration: Int) async {
        do {
            if snapshot.revision <= enrollment.revision {
                snapshot.revision = enrollment.revision + 1
                persist()
            }
            // Keep validation/tombstone context beyond delivery; an NSE marker alone cannot resurrect a cancelled event.
            let events = snapshot.events.filter { $0.fireAt + 300 > now().timeIntervalSince1970 }
            if events != snapshot.events { snapshot.events = events; changed() }
            // Let the backend complete its bounded APNs retry window after the original deadline.
            let outgoing = snapshot.events.filter { $0.fireAt + 25 > now().timeIntervalSince1970 && !hasReceipt($0.version) }
            var sent = RemoteNotificationSnapshot(revision: snapshot.revision, events: outgoing.map(\.publicPayload))
            if enrollment.flowAlertsSupported, allowsChannel(), var binding = snapshot.flow {
                binding.channel = sessionChannel(binding.sessionID)
                sent.flow = binding
            }
            let account = accountGeneration
            let batch = NotificationAuthorityBatch(snapshot: snapshot, outgoing: outgoing)
            var resolved = false
            if enrollment.serverAuthoritySupported {
                sent.endedFlows = []
                sent.tasks = []
                if allowsChannel(), !batch.isEmpty {
                    do {
                        let channels = try await resolveBatch(batch.sessions, batch.taskIDs)
                        guard batch.sessions.allSatisfy({ channels.flows[$0] != nil }),
                              batch.taskIDs.allSatisfy({ channels.tasks[$0] != nil }) else {
                            throw URLError(.cannotDecodeContentData)
                        }
                        batch.attach(to: &sent, channels: channels)
                        resolved = true
                    } catch {
                        Self.logger.error("Shared notification channels unavailable. Retrying.")
                        scheduleRetry()
                        // The server can still use previous routes for this installation.
                    }
                }
            }
            guard accountGeneration == account, remoteEnabled, registered, generation == expectedGeneration,
                  snapshot.revision == sent.revision, !Task.isCancelled else { return }
            let accepted = try await transport.replace(sent)
            guard registered, remoteEnabled, generation == expectedGeneration, !Task.isCancelled else { return }
            guard accepted else { scheduleRetry(); return }
            Self.logger.info("Server accepted schedule revision \(sent.revision), events \(sent.events.count)")
            if resolved, accountGeneration == account {
                for id in batch.taskIDs {
                    if let change = snapshot.taskChanges?[id], !change.active, batch.cancelled(id, at: change.updatedAt) {
                        acknowledgedTaskCancellations[id] = change.updatedAt
                    }
                }
                batch.acknowledge(in: &snapshot)
                persist()
                if batch.hasMore { changed() }
            }
        } catch {
            Self.logger.error("Schedule upload failed. Retrying latest revision.")
            if generation == expectedGeneration, !Task.isCancelled { scheduleRetry() }
        }
    }

    private func synchronizeLiveActivityBoundary(transport: any RemoteNotificationTransport,
                                                enrollment: RemoteNotificationEnrollment,
                                                generation expectedGeneration: Int) async {
        if enrollment.liveActivityRevision != liveActivitySnapshot.revision {
            liveActivityNeedsSync = true
        }
        let resolvedChannel: String?
        if let event = liveActivitySnapshot.event, event.runtime != nil, enrollment.flowModeSupported, allowsChannel() {
            resolvedChannel = sessionChannel(event.sessionID)
        } else {
            resolvedChannel = nil
        }
        guard liveActivityNeedsSync else { return }
        if liveActivitySnapshot.revision <= enrollment.liveActivityRevision {
            guard enrollment.liveActivityRevision < Int64.max else { return }
            liveActivitySnapshot.revision = enrollment.liveActivityRevision + 1
        }
        persistLiveActivityRevision()
        let source = liveActivitySnapshot
        var sent = source
        if var event = source.event, event.runtime != nil {
            if let resolvedChannel {
                event.channel = resolvedChannel
                sent.event = event
            } else {
                sent.event = event.legacyBoundary(at: now())
            }
        }
        guard registered, remoteEnabled, generation == expectedGeneration,
              liveActivitySnapshot == source, !Task.isCancelled else { return }
        do {
            let accepted = try await transport.replaceLiveActivityBoundary(sent)
            guard registered, remoteEnabled, generation == expectedGeneration, !Task.isCancelled else { return }
            guard accepted else { scheduleRetry(); return }
            // A late ACK cannot discard a newer pause/cancel/context/token revision.
            if liveActivitySnapshot == source { liveActivityNeedsSync = false }
        } catch {
            if generation == expectedGeneration, !Task.isCancelled { scheduleRetry() }
        }
    }
    private func reconcileDeliveredNotifications() async {
        for request in await center.delivered() where request.trigger is UNPushNotificationTrigger {
            await receive(userInfo: request.content.userInfo)
        }
    }
    private static func owns(_ id: String) -> Bool { id.hasPrefix("flow.") || id.hasPrefix("task.reminder.") }
}

@MainActor
private final class RemoteNotificationPresentationDelegate: NSObject, UNUserNotificationCenterDelegate {
    private weak var runtime: NotificationDeliveryRuntime?
    init(runtime: NotificationDeliveryRuntime) { self.runtime = runtime }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        Task { @MainActor [weak self] in
            let remote = notification.request.trigger is UNPushNotificationTrigger
            let info = notification.request.content.userInfo
            let valid = remote ? await self?.runtime?.shouldPresentRemote(userInfo: info) == true :
                self?.runtime?.shouldPresentLocal(userInfo: info) == true
            let id = info["local_identifier"] as? String ?? notification.request.identifier
            completionHandler(valid && id.hasPrefix("task.reminder.") ? [.banner, .sound] : [])
        }
    }
}

/// Keeps the Domain protocol independent of the Application transport owner.
@MainActor
final class RoutedFlowUserNotificationCenter: FlowUserNotificationCenter {
    private let local = SystemFlowUserNotificationCenter()
    func requestAuthorization(options: UNAuthorizationOptions,
        completionHandler: @escaping @Sendable (Bool, (any Error)?) -> Void) {
        local.requestAuthorization(options: options, completionHandler: completionHandler)
    }
    func add(_ request: UNNotificationRequest,
        withCompletionHandler completionHandler: (@Sendable ((any Error)?) -> Void)?) {
        NotificationDeliveryRuntime.shared.add(request, completion: completionHandler)
    }
    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {
        if identifiers.contains("flow.focusFinished") {
            NotificationDeliveryRuntime.shared.clearFlowAlertBinding()
        }
        NotificationDeliveryRuntime.shared.removePending(identifiers)
    }
    func removeDeliveredNotifications(withIdentifiers identifiers: [String]) {
        NotificationDeliveryRuntime.shared.removeDelivered(identifiers)
    }
    func clearBadge() { local.clearBadge() }
}

@MainActor
private final class HTTPRemoteNotificationTransport: RemoteNotificationTransport {
    private struct Identity: Codable { let id: String; let secret: String }
    private struct Enrollment: Encodable { let token: String; let environment: String; let platform: String }
    private struct Accepted: Decodable { let accepted: Bool; let revision: Int64 }
    private enum Failure: Error { case keychain, response }
    private let endpoint: URL
    private let identity: Identity
    private let session: URLSession
    init(endpoint: URL, existingIdentityOnly: Bool = false, rotateIdentity: Bool = false) throws {
        self.endpoint = endpoint
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 20
        config.httpShouldSetCookies = false
        config.urlCache = nil
        session = URLSession(configuration: config)
        let authentication = LAContext()
        authentication.interactionNotAllowed = true
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.shigorefu.thruflow.notifications.v1",
            kSecAttrAccount as String: endpoint.absoluteString, kSecAttrSynchronizable as String: false,
            kSecUseAuthenticationContext as String: authentication]
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SilentKeychain.perform(query) { SecItemCopyMatching(query as CFDictionary, &result) }
        if !rotateIdentity, status == errSecSuccess, let data = result as? Data,
           let stored = try? JSONDecoder().decode(Identity.self, from: data) { identity = stored }
        else if !existingIdentityOnly && (status == errSecItemNotFound || (rotateIdentity && status == errSecSuccess)) {
            var random = [UInt8](repeating: 0, count: 32)
            guard SecRandomCopyBytes(kSecRandomDefault, random.count, &random) == errSecSuccess else { throw Failure.keychain }
            identity = Identity(id: UUID().uuidString, secret: random.map { String(format: "%02x", $0) }.joined())
            query.removeValue(forKey: kSecReturnData as String)
            query.removeValue(forKey: kSecMatchLimit as String)
#if !os(macOS)
            query.removeValue(forKey: kSecUseAuthenticationContext as String)
#endif
            query[kSecValueData as String] = try JSONEncoder().encode(identity)
            query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            if status == errSecSuccess {
                let value = query.removeValue(forKey: kSecValueData as String)!
                query[kSecUseAuthenticationContext as String] = authentication
                let updateStatus = SilentKeychain.perform(query) {
                    SecItemUpdate(query as CFDictionary, [kSecValueData as String: value] as CFDictionary)
                }
                guard updateStatus == errSecSuccess else { throw Failure.keychain }
            } else {
                let addStatus = SilentKeychain.perform(query) { SecItemAdd(query as CFDictionary, nil) }
                guard addStatus == errSecSuccess else { throw Failure.keychain }
            }
        } else { throw Failure.keychain }
    }
    func enroll(token: String, environment: String) async throws -> RemoteNotificationEnrollment {
#if os(macOS)
        let platform = "macOS"
#else
        let platform = "iOS"
#endif
        let data = try await put(path: "v1/installations/\(identity.id)",
            body: JSONEncoder().encode(Enrollment(token: token, environment: environment, platform: platform)))
        return try JSONDecoder().decode(RemoteNotificationEnrollment.self, from: data)
    }
    func replace(_ snapshot: RemoteNotificationSnapshot) async throws -> Bool {
        let data = try await put(path: "v1/installations/\(identity.id)/schedule", body: JSONEncoder().encode(snapshot))
        let response = try JSONDecoder().decode(Accepted.self, from: data)
        return response.accepted && response.revision == snapshot.revision
    }
    func replaceLiveActivityBoundary(_ snapshot: RemoteLiveActivityBoundarySnapshot) async throws -> Bool {
        let data = try await put(path: "v1/installations/\(identity.id)/live-activity", body: JSONEncoder().encode(snapshot))
        let response = try JSONDecoder().decode(Accepted.self, from: data)
        return response.accepted && response.revision == snapshot.revision
    }
    func publishFlowMode(_ mode: RemoteFlowMode) async throws -> Bool {
        guard mode.channel != nil else { return false }
        let data = try await put(path: "v1/installations/\(identity.id)/flow-mode", body: JSONEncoder().encode(mode))
        let response = try JSONDecoder().decode(Accepted.self, from: data)
        return response.accepted && response.revision == Int64(mode.runtime.revision)
    }
    func cancelPendingRequests() { session.invalidateAndCancel() }

    func renewed() throws -> any RemoteNotificationTransport {
        try HTTPRemoteNotificationTransport(endpoint: endpoint, rotateIdentity: true)
    }

    func revoke() async throws {
        // The scheduling session was invalidated first. A fresh, short-lived
        // session performs only this deliberate final request for the old identity.
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 20
        config.httpShouldSetCookies = false
        config.urlCache = nil
        let revocationSession = URLSession(configuration: config)
        defer { revocationSession.invalidateAndCancel() }
        var request = URLRequest(url: endpoint.appendingPathComponent("v1/installations/\(identity.id)"))
        request.httpMethod = "DELETE"
        request.setValue("Bearer \(identity.secret)", forHTTPHeaderField: "Authorization")
        let (_, response) = try await revocationSession.data(for: request)
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else { throw Failure.response }
    }

    private func put(path: String, body: Data) async throws -> Data {
        var request = URLRequest(url: endpoint.appendingPathComponent(path))
        request.httpMethod = "PUT"
        request.setValue("Bearer \(identity.secret)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else { throw Failure.response }
        return data
    }
}

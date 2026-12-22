import Foundation
import Testing
import UserNotifications
@testable import ThruFlow

@MainActor
struct NotificationDeliveryRuntimeTests {
    @Test func liveActivityWireUsesOnlyMetadataAndExplicitNullCancellation() throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        let event = fixture.boundary()
        let encoded = try JSONEncoder().encode(RemoteLiveActivityBoundarySnapshot(revision: 7, event: event))
        let payload = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(Set(payload.keys) == ["revision", "event"])
        let metadata = try #require(payload["event"] as? [String: Any])
        #expect(Set(metadata.keys) == ["activityID", "token", "environment", "sessionID", "version",
                                      "modeRawValue", "status", "timerKind", "timerStartedAt", "plannedEndAt"])
        #expect(metadata["timerStartedAt"] as? Double == event.timerStartedAt.timeIntervalSinceReferenceDate)
        #expect(metadata["plannedEndAt"] as? Double == event.plannedEndAt.timeIntervalSinceReferenceDate)
        let cancelled = try JSONEncoder().encode(RemoteLiveActivityBoundarySnapshot(revision: 8, event: nil))
        let cancellation = try #require(JSONSerialization.jsonObject(with: cancelled) as? [String: Any])
        #expect(cancellation["event"] is NSNull)
        let alert = try JSONEncoder().encode(RemoteNotificationSnapshot(revision: 9))
        let alertPayload = try #require(JSONSerialization.jsonObject(with: alert) as? [String: Any])
        #expect(Set(alertPayload.keys) == ["revision", "events"])
    }

    @Test func compatibleReceiverRegistersMetadataAndAnOldServerGetsOnlyTheBoundary() async throws {
        let f = Fixture()
        defer { f.clean() }
        let capability = String(repeating: "ab", count: 32)
        let runtime = NotificationDeliveryRuntime(center: f.center, defaults: f.defaults, transport: f.transport,
            enabled: { true }, systemHooks: false, supportsLiveActivities: true,
            resolveChannel: { _ in capability }, allowsChannel: { true })
        var event = f.boundary()
        event.runtime = FlowActivityRuntimeStamp(updatedAt: .now, revision: 3, mutationID: UUID())
        event.remainingSeconds = 120
        event.progress = 0.4
        f.transport.liveActivityReady = true
        runtime.setLiveActivityBoundary(event)
        runtime.registerDeviceToken(Data([1]), environment: "sandbox")
        await runtime.waitUntilIdle()
        let legacy = try #require(f.transport.liveActivitySnapshots.last?.event)
        #expect(legacy.runtime == nil && legacy.channel == nil)
        f.transport.flowModeSupported = true
        runtime.registerDeviceToken(Data([1]), environment: "sandbox")
        await runtime.waitUntilIdle()
        let extended = try #require(f.transport.liveActivitySnapshots.last?.event)
        #expect(extended.channel == capability && extended.runtime == event.runtime)
        let uploads = f.transport.liveActivitySnapshots.count
        event.remainingSeconds = 118
        event.progress = 0.41
        runtime.setLiveActivityBoundary(event)
        await runtime.waitUntilIdle()
        #expect(f.transport.liveActivitySnapshots.count == uploads)
        runtime.setLiveActivityBoundary(nil)
        await runtime.waitUntilIdle()
        #expect(f.transport.liveActivitySnapshots.last?.event == nil)
    }

    @Test func modePublisherRequiresChannelAndKeepsOnlyLatestPendingCommit() async throws {
        let f = Fixture()
        defer { f.clean() }
        let capability = String(repeating: "ef", count: 32)
        let runtime = NotificationDeliveryRuntime(center: f.center, defaults: f.defaults, transport: f.transport,
            enabled: { true }, systemHooks: false, supportsLiveActivities: false,
            resolveChannel: { _ in capability }, allowsChannel: { true })
        f.transport.flowModeSupported = true
        let stamp = FlowActivityRuntimeStamp(updatedAt: .now, revision: 7, mutationID: UUID())
        var content = FlowLiveActivityContent(sessionID: UUID(), taskEmoji: "", taskTitle: "private",
            areaEmoji: "", areaName: "private", areaColorHex: "", modeRawValue: "sprint", modeName: "",
            status: .focus, timerKind: .focus, timerStartedAt: .now, plannedEndAt: f.fireDate,
            remainingSeconds: 720, progress: 0, updatedAt: .now, runtime: stamp)
        runtime.publishFlowMode(content)
        content.runtime = FlowActivityRuntimeStamp(updatedAt: stamp.updatedAt, revision: 8, mutationID: UUID())
        content.modeRawValue = "fiftyTen"
        runtime.publishFlowMode(content)
        runtime.registerDeviceToken(Data([1]), environment: "sandbox")
        await runtime.waitUntilIdle()
        #expect(f.transport.modePublications.count == 1)
        let sent = try #require(f.transport.modePublications.first)
        #expect(sent.runtime == content.runtime && sent.channel == capability && sent.modeRawValue == "fiftyTen")
        let data = try JSONEncoder().encode(sent)
        #expect(!String(decoding: data, as: UTF8.self).contains("private"))
        runtime.setRemoteEnabled(false)
        runtime.publishFlowMode(content)
        await runtime.waitUntilIdle()
        #expect(f.transport.modePublications.count == 1)
    }

    @Test func flowAlertBindingDoesNotRequireAnActivityAndSilentCancellationIsVersionScoped() async throws {
        let f = Fixture()
        defer { f.clean() }
        let capability = String(repeating: "ef", count: 32)
        f.transport.flowAlertsSupported = true
        let runtime = NotificationDeliveryRuntime(center: f.center, defaults: f.defaults, transport: f.transport,
            enabled: { true }, systemHooks: false, supportsLiveActivities: false,
            resolveChannel: { _ in capability }, allowsChannel: { true })
        let session = UUID()
        let stamp = FlowActivityRuntimeStamp(updatedAt: .now, revision: 1, mutationID: UUID())
        runtime.bindFlowAlerts(sessionID: session, runtime: stamp)
        runtime.registerDeviceToken(Data([1]), environment: "sandbox")
        let id = "flow.focusFinished.test"
        let request = UNNotificationRequest(identifier: id, content: UNMutableNotificationContent(),
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 600, repeats: false))
        try await runtime.add(request)
        try await runtime.add(f.request())
        await runtime.waitUntilIdle()
        let sent = try #require(f.transport.snapshots.last)
        #expect(sent.flow?.channel == capability)
        #expect(sent.flow?.runtime == stamp)
        #expect(sent.flow?.sessionID == session)
        let version = try #require(sent.events.first { $0.identifier == id }?.version)
        let taskVersion = try #require(sent.events.first { $0.identifier.hasPrefix("task.") }?.version)
        #expect(await runtime.receive(userInfo: ["cancel_flow_versions": [version, taskVersion]]))
        #expect(f.center.logicalRequest(id) == nil)
        #expect(f.center.requests.isEmpty)
        #expect(runtime.scheduledTaskEvents.first?.version == taskVersion)
        try await runtime.add(request)
        await runtime.waitUntilIdle()
        #expect(!(await runtime.receive(userInfo: ["cancel_flow_versions": [version]])))
        #expect(f.center.requests.isEmpty)
        #expect(f.transport.snapshots.last?.events.contains { $0.identifier == id } == true)
    }

    @Test func legacyEnrollmentDisablesOnlyTheUnsupportedActivityLane() async throws {
        let old = try JSONDecoder().decode(RemoteNotificationEnrollment.self,
            from: Data(#"{"ready":true,"revision":12}"#.utf8))
        #expect(old.ready)
        #expect(!old.liveActivityReady)
        #expect(old.liveActivityRevision == 0)
        #expect(!old.liveActivitySupported)
        let current = try JSONDecoder().decode(RemoteNotificationEnrollment.self,
            from: Data(#"{"ready":true,"revision":12,"liveActivityReady":true,"liveActivityRevision":4}"#.utf8))
        #expect(current.liveActivityReady)
        #expect(current.liveActivityRevision == 4)
        let fixture = Fixture()
        defer { fixture.clean() }
        fixture.runtime.setLiveActivityBoundary(fixture.boundary())
        fixture.runtime.registerDeviceToken(Data([1]), environment: "sandbox")
        try await fixture.runtime.add(fixture.request())
        await fixture.runtime.waitUntilIdle()
        #expect(fixture.transport.liveActivitySnapshots.isEmpty)
        #expect(fixture.runtime.retryDeadline == nil)
        #expect(fixture.transport.snapshots.last?.events.count == 1)
        fixture.transport.liveActivityReady = true
        fixture.runtime.registerDeviceToken(Data([1]), environment: "sandbox")
        await fixture.runtime.waitUntilIdle()
        #expect(fixture.transport.liveActivitySnapshots.last?.event != nil)
    }

    @Test func unreadyProviderStillAcceptsSupportedLaneCancellation() async throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        fixture.transport.liveActivityReady = true
        fixture.transport.liveActivitySupported = true
        fixture.runtime.setLiveActivityBoundary(fixture.boundary())
        fixture.runtime.registerDeviceToken(Data([1]), environment: "sandbox")
        await fixture.runtime.waitUntilIdle()
        fixture.transport.ready = false
        fixture.transport.liveActivityReady = false
        fixture.runtime.setLiveActivityBoundary(nil)
        await fixture.runtime.waitUntilIdle()
        #expect(fixture.transport.liveActivitySnapshots.count == 2)
        #expect(fixture.transport.liveActivitySnapshots.last?.event == nil)
    }

#if os(macOS)
    @Test func macOSIgnoresEvenErroneouslyAdvertisedActivityCapability() async {
        let fixture = Fixture()
        defer { fixture.clean() }
        let transport = FakeRemoteTransport()
        transport.liveActivityReady = true
        transport.liveActivitySupported = true
        let runtime = NotificationDeliveryRuntime(center: fixture.center, defaults: fixture.defaults,
            transport: transport, enabled: { true }, systemHooks: false)
        runtime.setLiveActivityBoundary(fixture.boundary())
        runtime.registerDeviceToken(Data([1]), environment: "sandbox")
        await runtime.waitUntilIdle()
        #expect(transport.liveActivitySnapshots.isEmpty)
        #expect(runtime.retryDeadline == nil)
        #expect(fixture.defaults.object(forKey: "notifications.remote.liveActivityRevision.v1") == nil)
    }
#endif

    @Test func liveActivitySchedulesEvenWhenOrdinaryAlertTransportFails() async throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        fixture.transport.liveActivityReady = true
        fixture.transport.failsAlerts = true
        let event = fixture.boundary()
        fixture.runtime.setLiveActivityBoundary(event)
        try await fixture.runtime.add(fixture.request())
        fixture.runtime.registerDeviceToken(Data([1]), environment: "sandbox")
        await fixture.runtime.waitUntilIdle()
        #expect(fixture.transport.liveActivitySnapshots.last?.event == event)
        let local = try #require(fixture.runtime.scheduledTaskEvents.first).localRequest()
        #expect(fixture.center.requests.isEmpty)
        #expect(abs(local.fireDate!.timeIntervalSince(fixture.fireDate)) < 2)
        #expect(fixture.center.requests.isEmpty)
    }

    @Test func activityFailureNeverChangesAcceptedAlertOrCreatesAnAlert() async throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        fixture.transport.liveActivityReady = true
        fixture.transport.failsLiveActivities = true
        fixture.runtime.setLiveActivityBoundary(fixture.boundary())
        try await fixture.runtime.add(fixture.request())
        fixture.runtime.registerDeviceToken(Data([1]), environment: "sandbox")
        await fixture.runtime.waitUntilIdle()
        let local = try #require(fixture.runtime.scheduledTaskEvents.first).localRequest()
        #expect(fixture.center.requests.isEmpty)
        #expect(abs(local.fireDate!.timeIntervalSince(fixture.fireDate)) < 2)
        #expect(fixture.center.requests.isEmpty)
        #expect(fixture.runtime.retryDeadline != nil)
        fixture.transport.failsLiveActivities = false
        fixture.runtime.registerDeviceToken(Data([1]), environment: "sandbox")
        await fixture.runtime.waitUntilIdle()
        #expect(fixture.runtime.retryDeadline == nil)
    }

    @Test func ordinaryAlertChangesNeverCancelOrReuploadAnAcceptedActivity() async throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        fixture.transport.liveActivityReady = true
        let event = fixture.boundary()
        fixture.runtime.setLiveActivityBoundary(event)
        fixture.runtime.registerDeviceToken(Data([1]), environment: "sandbox")
        await fixture.runtime.waitUntilIdle()
        let count = fixture.transport.liveActivitySnapshots.count
        try await fixture.runtime.add(fixture.request())
        await fixture.runtime.waitUntilIdle()
        fixture.runtime.removePending([fixture.identifier])
        await fixture.runtime.waitUntilIdle()
        fixture.runtime.setLiveActivityBoundary(event)
        await fixture.runtime.waitUntilIdle()
        #expect(fixture.transport.liveActivitySnapshots.count == count)
        #expect(fixture.transport.liveActivitySnapshots.last?.event == event)
    }

    @Test func pauseDuringActivityAcceptanceSendsNewerCancellationAndRejectsStaleAck() async throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        fixture.transport.liveActivityReady = true
        fixture.runtime.setLiveActivityBoundary(fixture.boundary())
        fixture.transport.onLiveActivityReplace = { fixture.runtime.setLiveActivityBoundary(nil) }
        fixture.runtime.registerDeviceToken(Data([1]), environment: "sandbox")
        await fixture.runtime.waitUntilIdle()
        #expect(fixture.transport.liveActivitySnapshots.first?.event != nil)
        #expect(fixture.transport.liveActivitySnapshots.last?.event == nil)
        #expect(fixture.transport.liveActivitySnapshots.count == 2)
        #expect(fixture.transport.liveActivitySnapshots[1].revision > fixture.transport.liveActivitySnapshots[0].revision)
        #expect(fixture.center.requests.isEmpty)
    }

    @Test func rotatedActivityTokenDuringAcceptanceKeepsNewVersionAndRevision() async throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        fixture.transport.liveActivityReady = true
        let original = fixture.boundary()
        let rotated = fixture.boundary(token: String(repeating: "ab", count: 32), version: UUID())
        fixture.runtime.setLiveActivityBoundary(original)
        fixture.transport.onLiveActivityReplace = { fixture.runtime.setLiveActivityBoundary(rotated) }
        fixture.runtime.registerDeviceToken(Data([1]), environment: "sandbox")
        await fixture.runtime.waitUntilIdle()
        #expect(fixture.transport.liveActivitySnapshots.first?.event == original)
        #expect(fixture.transport.liveActivitySnapshots.last?.event == rotated)
        #expect(fixture.transport.liveActivitySnapshots[1].revision > fixture.transport.liveActivitySnapshots[0].revision)
    }

    @Test func disablingDuringActivityAcceptanceRevokesOnceAndNeverRetriesTheLane() async {
        let fixture = Fixture()
        defer { fixture.clean() }
        fixture.transport.liveActivityReady = true
        let event = fixture.boundary()
        fixture.runtime.setLiveActivityBoundary(event)
        fixture.transport.onLiveActivityReplace = { fixture.runtime.setRemoteEnabled(false) }
        fixture.runtime.registerDeviceToken(Data([1]), environment: "sandbox")
        await fixture.runtime.waitUntilIdle()
        let attempts = fixture.transport.liveActivitySnapshots.count
        fixture.runtime.setLiveActivityBoundary(event)
        fixture.runtime.registerDeviceToken(Data([2]), environment: "sandbox")
        await fixture.runtime.waitUntilIdle()
        #expect(fixture.transport.revocationCount == 1)
        #expect(fixture.transport.cancellationCount == 1)
        #expect(fixture.transport.liveActivitySnapshots.count == attempts)
        #expect(fixture.runtime.retryDeadline == nil)
    }

    @Test func relaunchCancelsUnvalidatedActivityWithoutRestoringItsToken() async throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        fixture.transport.liveActivityReady = true
        let event = fixture.boundary()
        fixture.runtime.setLiveActivityBoundary(event)
        fixture.runtime.registerDeviceToken(Data([1]), environment: "sandbox")
        await fixture.runtime.waitUntilIdle()
        let previous = try #require(fixture.transport.liveActivitySnapshots.last)
        let transport = FakeRemoteTransport()
        transport.liveActivityReady = true
        transport.liveActivityRevision = previous.revision
        let restored = NotificationDeliveryRuntime(center: fixture.center, defaults: fixture.defaults,
            transport: transport, enabled: { true }, systemHooks: false, supportsLiveActivities: true)
        restored.registerDeviceToken(Data([1]), environment: "sandbox")
        await restored.waitUntilIdle()
        let cancellation = try #require(transport.liveActivitySnapshots.last)
        #expect(cancellation.event == nil)
        #expect(cancellation.revision > previous.revision)
        #expect(fixture.defaults.object(forKey: "notifications.remote.liveActivityRevision.v1") is NSNumber)
        #expect(!fixture.defaults.dictionaryRepresentation().values.contains { String(describing: $0).contains(event.token) })
    }

    @Test func activityRevisionRebasesIndependentlyFromOrdinaryAlerts() async throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        fixture.transport.liveActivityReady = true
        let remoteRevision = Int64.max / 2
        fixture.transport.liveActivityRevision = remoteRevision
        fixture.runtime.setLiveActivityBoundary(fixture.boundary())
        fixture.runtime.registerDeviceToken(Data([1]), environment: "sandbox")
        await fixture.runtime.waitUntilIdle()
        #expect(fixture.transport.liveActivitySnapshots.first?.revision == remoteRevision + 1)
        #expect(fixture.transport.snapshots.first?.revision != remoteRevision + 1)
    }

    @Test func isolatedRuntimeNeverPersistsOrSendsActivityMetadata() async {
        let fixture = Fixture(enabled: false)
        defer { fixture.clean() }
        fixture.transport.liveActivityReady = true
        fixture.runtime.setLiveActivityBoundary(fixture.boundary())
        fixture.runtime.registerDeviceToken(Data([1]), environment: "sandbox")
        await fixture.runtime.waitUntilIdle()
        #expect(fixture.transport.liveActivitySnapshots.isEmpty)
        #expect(fixture.defaults.object(forKey: "notifications.remote.liveActivityRevision.v1") == nil)
    }

    @Test func failedEnrollmentCreatesOneRetryAndSuccessOrDisableClearsIt() async throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        fixture.transport.ready = false
        fixture.runtime.registerDeviceToken(Data([1]), environment: "production")
        await fixture.runtime.waitUntilIdle()
        #expect(fixture.runtime.retryDeadline != nil)
        #expect(fixture.transport.enrollmentCount == 1)
        fixture.transport.ready = true
        fixture.runtime.registerDeviceToken(Data([1]), environment: "production")
        await fixture.runtime.waitUntilIdle()
        #expect(fixture.runtime.retryDeadline == nil)
        fixture.transport.ready = false
        fixture.runtime.registerDeviceToken(Data([1]), environment: "production")
        await fixture.runtime.waitUntilIdle()
        #expect(fixture.runtime.retryDeadline != nil)
        fixture.runtime.setRemoteEnabled(false)
        #expect(fixture.runtime.retryDeadline == nil)
    }

    @Test func unreadyServerQueuesIntentWithoutSchedulingLocally() async throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        fixture.transport.ready = false
        fixture.runtime.registerDeviceToken(Data([1, 2]), environment: "sandbox")
        let request = fixture.request()
        try await fixture.runtime.add(request)
        await fixture.runtime.waitUntilIdle()
        let local = try #require(fixture.runtime.scheduledTaskEvents.first).localRequest()
        #expect(fixture.center.requests.isEmpty)
        #expect(local.content.body == "Private task title")
        #expect(abs(local.fireDate!.timeIntervalSince(fixture.fireDate)) < 2)
        #expect(fixture.transport.snapshots.isEmpty)
    }

    @Test func durableAcceptanceLeavesNoLocalRequestAndExportsOnlyGenericTaskCopy() async throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        fixture.runtime.registerDeviceToken(Data([1]), environment: "production")
        let request = fixture.request()
        try await fixture.runtime.add(request)
        await fixture.runtime.waitUntilIdle()
        let local = try #require(fixture.runtime.scheduledTaskEvents.first).localRequest()
        #expect(fixture.center.requests.isEmpty)
        #expect(abs(local.fireDate!.timeIntervalSince(fixture.fireDate)) < 2)
        #expect(local.content.body == "Private task title")
        #expect(local.content.userInfo["taskReminderDate"] as? Double == fixture.fireDate.timeIntervalSince1970)
        let sent = try #require(fixture.transport.snapshots.last?.events.first)
        #expect(sent.title == "タスクの時間です")
        #expect(sent.body.isEmpty)
        #expect(sent.fireAt == fixture.fireDate.timeIntervalSince1970)
        #expect(!fixture.runtime.scheduledTaskEvents.isEmpty)
        #expect(fixture.center.requests.isEmpty)
    }

    @Test func receiptMustMatchCurrentVersionAndNeverCancelsRescheduledTask() async throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        let request = fixture.request()
        try await fixture.runtime.add(request)
        let first = try #require(fixture.runtime.scheduledTaskEvents.first).localRequest()
        #expect(fixture.center.requests.isEmpty)
        let moved = fixture.request(date: fixture.fireDate.addingTimeInterval(60))
        try await fixture.runtime.add(moved)
        let second = try #require(fixture.runtime.scheduledTaskEvents.first).localRequest()
        #expect(fixture.center.requests.isEmpty)
        #expect(first.content.userInfo["event_version"] as? String != second.content.userInfo["event_version"] as? String)
        #expect(!(await fixture.runtime.receive(userInfo: first.content.userInfo)))
        await fixture.runtime.waitUntilIdle()
        #expect(!fixture.runtime.scheduledTaskEvents.isEmpty)
        #expect(fixture.center.requests.isEmpty)
        #expect(await fixture.runtime.receive(userInfo: second.content.userInfo))
        await fixture.runtime.waitUntilIdle()
        #expect(fixture.center.logicalRequest(request.identifier) == nil)
        #expect(await fixture.runtime.receive(userInfo: second.content.userInfo))
    }

    @Test func cancelDuringServerAcceptanceCannotResurrectLocalOrRemoteEvent() async throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        let request = fixture.request()
        try await fixture.runtime.add(request)
        fixture.transport.onReplace = { fixture.runtime.removePending([request.identifier]) }
        fixture.runtime.registerDeviceToken(Data([1]), environment: "sandbox")
        await fixture.runtime.waitUntilIdle()
        #expect(fixture.center.logicalRequest(request.identifier) == nil)
        #expect(fixture.transport.snapshots.last?.events.isEmpty == true)
        #expect(fixture.transport.snapshots.map(\.revision).sorted() == fixture.transport.snapshots.map(\.revision))
    }

    @Test func registrationFailureRetainsIntentAndNoSavedTokenEnablesRelaunch() async throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        fixture.runtime.registerDeviceToken(Data([1]), environment: "sandbox")
        try await fixture.runtime.add(fixture.request())
        await fixture.runtime.waitUntilIdle()
        fixture.runtime.registrationFailed()
        await fixture.runtime.waitUntilIdle()
        let local = try #require(fixture.runtime.scheduledTaskEvents.first).localRequest()
        #expect(fixture.center.requests.isEmpty)
        #expect(abs(local.fireDate!.timeIntervalSince(fixture.fireDate)) < 2)
        let transport = FakeRemoteTransport()
        let restored = NotificationDeliveryRuntime(center: fixture.center, defaults: fixture.defaults,
            transport: transport, enabled: { true }, systemHooks: false)
        restored.start()
        await restored.waitUntilIdle()
        #expect(transport.enrollmentCount == 0)
        restored.registerDeviceToken(Data([2]), environment: "production")
        await restored.waitUntilIdle()
        #expect(transport.snapshots.last?.events.count == 1)
    }

    @Test func receiptBeforeServerAcknowledgmentPreventsFallbackRecreation() async throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        try await fixture.runtime.add(fixture.request())
        let local = try #require(fixture.runtime.scheduledTaskEvents.first).localRequest()
        #expect(fixture.center.requests.isEmpty)
        fixture.transport.onReplaceAsync = { _ = await fixture.runtime.receive(userInfo: local.content.userInfo) }
        fixture.runtime.registerDeviceToken(Data([1]), environment: "sandbox")
        await fixture.runtime.waitUntilIdle()
        #expect(fixture.center.logicalRequest(fixture.identifier) == nil)
        #expect(fixture.transport.snapshots.last?.events.isEmpty == true)
    }

    @Test func disabledRuntimeStaysFullyLocal() async throws {
        let fixture = Fixture(enabled: false)
        defer { fixture.clean() }
        fixture.runtime.registerDeviceToken(Data([1]), environment: "sandbox")
        try await fixture.runtime.add(fixture.request())
        await fixture.runtime.waitUntilIdle()
        let local = try #require(fixture.center.logicalRequest(fixture.identifier))
        #expect(local.content.userInfo["event_version"] == nil)
        #expect(fixture.transport.enrollmentCount == 0)
    }

    @Test func disablingRestoresFutureLocalDeadlineAndStopsAllLaterSynchronization() async throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        fixture.runtime.registerDeviceToken(Data([1]), environment: "sandbox")
        try await fixture.runtime.add(fixture.request())
        await fixture.runtime.waitUntilIdle()
        fixture.runtime.setRemoteEnabled(false)
        await fixture.runtime.waitUntilIdle()
        let local = try #require(fixture.center.logicalRequest(fixture.identifier))
        #expect(abs(local.fireDate!.timeIntervalSince(fixture.fireDate)) < 2)
        #expect(fixture.transport.revocationCount == 1)
        #expect(fixture.transport.cancellationCount == 1)
        #expect(!fixture.runtime.revocationUnconfirmed)
        let enrollments = fixture.transport.enrollmentCount
        fixture.runtime.registerDeviceToken(Data([2]), environment: "production")
        try await fixture.runtime.add(fixture.request(date: fixture.fireDate.addingTimeInterval(60)))
        await fixture.runtime.waitUntilIdle()
        #expect(fixture.transport.enrollmentCount == enrollments)
        #expect(fixture.transport.revocationCount == 1)
        #expect(!(await fixture.runtime.receive(userInfo: local.content.userInfo)))
    }

    @Test func disablingDuringEnrollmentNeverSendsSnapshot() async throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        try await fixture.runtime.add(fixture.request())
        fixture.transport.onEnroll = { fixture.runtime.setRemoteEnabled(false) }
        fixture.runtime.registerDeviceToken(Data([1]), environment: "sandbox")
        await fixture.runtime.waitUntilIdle()
        #expect(fixture.transport.snapshots.isEmpty)
        #expect(fixture.transport.revocationCount == 1)
    }

    @Test func disablingDuringAcceptanceCannotReapplySafetyDelay() async throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        try await fixture.runtime.add(fixture.request())
        fixture.transport.onReplace = { fixture.runtime.setRemoteEnabled(false) }
        fixture.runtime.registerDeviceToken(Data([1]), environment: "sandbox")
        await fixture.runtime.waitUntilIdle()
        let local = try #require(fixture.center.logicalRequest(fixture.identifier))
        #expect(abs(local.fireDate!.timeIntervalSince(fixture.fireDate)) < 2)
        #expect(fixture.transport.revocationCount == 1)
    }

    @Test func offlineRevocationStaysUnconfirmedAcrossRelaunchWithoutRetry() async throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        fixture.transport.failsRevocation = true
        fixture.runtime.registerDeviceToken(Data([1]), environment: "sandbox")
        try await fixture.runtime.add(fixture.request())
        await fixture.runtime.waitUntilIdle()
        fixture.runtime.setRemoteEnabled(false)
        await fixture.runtime.waitUntilIdle()
        #expect(fixture.runtime.revocationUnconfirmed)
        let restoredTransport = FakeRemoteTransport()
        let restored = NotificationDeliveryRuntime(center: fixture.center, defaults: fixture.defaults,
            transport: restoredTransport, enabled: { true }, systemHooks: false)
        restored.start()
        restored.registerDeviceToken(Data([2]), environment: "sandbox")
        try await restored.add(fixture.request())
        await restored.waitUntilIdle()
        #expect(!restored.remoteEnabled)
        #expect(restored.revocationUnconfirmed)
        #expect(restoredTransport.enrollmentCount == 0)
        #expect(restoredTransport.revocationCount == 0)
    }

    @Test func reenableRotatesIdentityAndLateRevokeDoesNotDisableNewGeneration() async throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        fixture.runtime.registerDeviceToken(Data([1]), environment: "sandbox")
        try await fixture.runtime.add(fixture.request())
        await fixture.runtime.waitUntilIdle()
        let replacement = FakeRemoteTransport()
        fixture.transport.replacement = replacement
        let previousEnrollmentCount = fixture.transport.enrollmentCount
        fixture.runtime.setRemoteEnabled(false)
        fixture.runtime.setRemoteEnabled(true)
        fixture.runtime.registerDeviceToken(Data([2]), environment: "production")
        await fixture.runtime.waitUntilIdle()
        #expect(fixture.runtime.remoteEnabled)
        #expect(fixture.transport.renewalCount == 1)
        // Local restoration and its safety ACK can each request an idempotent
        // sync. Every enrollment must use the new identity's fresh registration.
        #expect(!replacement.enrollments.isEmpty)
        #expect(replacement.enrollments.allSatisfy { $0.token == "02" && $0.environment == "production" })
        #expect(fixture.transport.enrollmentCount == previousEnrollmentCount)
        #expect(replacement.snapshots.last?.events.count == 1)
        fixture.runtime.setRemoteEnabled(false)
        await fixture.runtime.waitUntilIdle()
        #expect(!fixture.runtime.remoteEnabled)
        #expect(replacement.revocationCount == 1)
        #expect(fixture.transport.revocationCount == 1)
        #expect(fixture.transport.enrollmentCount == previousEnrollmentCount)
    }

    @Test func laterSuccessfulRevocationCannotHideEarlierOfflineIdentity() async throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        fixture.transport.failsRevocation = true
        let replacement = FakeRemoteTransport()
        fixture.transport.replacement = replacement
        fixture.runtime.setRemoteEnabled(false)
        fixture.runtime.setRemoteEnabled(true)
        fixture.runtime.setRemoteEnabled(false)
        await fixture.runtime.waitUntilIdle()
        #expect(fixture.transport.revocationCount == 1)
        #expect(replacement.revocationCount == 1)
        #expect(fixture.runtime.revocationUnconfirmed)
        #expect(fixture.defaults.integer(forKey: "notification.remote.pendingRevocations") == 1)
    }

    @Test func oldReceiptCannotCancelReenabledServerGeneration() async throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        fixture.runtime.registerDeviceToken(Data([1]), environment: "sandbox")
        try await fixture.runtime.add(fixture.request())
        await fixture.runtime.waitUntilIdle()
        let old = try #require(fixture.runtime.scheduledTaskEvents.first).localRequest()
        #expect(fixture.center.requests.isEmpty)
        fixture.runtime.setRemoteEnabled(false)
        fixture.runtime.setRemoteEnabled(true)
        await fixture.runtime.waitUntilIdle()
        let current = try #require(fixture.runtime.scheduledTaskEvents.first).localRequest()
        #expect(fixture.center.requests.isEmpty)
        #expect(current.content.userInfo["event_version"] as? String != old.content.userInfo["event_version"] as? String)
        #expect(!(await fixture.runtime.receive(userInfo: old.content.userInfo)))
        #expect(!fixture.runtime.scheduledTaskEvents.isEmpty)
        #expect(fixture.center.requests.isEmpty)
    }

    @Test func disablingDoesNotReplayElapsedDeadline() async throws {
        let clock = MutableClock()
        let fixture = Fixture(now: { clock.date })
        defer { fixture.clean() }
        try await fixture.runtime.add(fixture.request())
        clock.date = fixture.fireDate.addingTimeInterval(10)
        fixture.runtime.setRemoteEnabled(false)
        await fixture.runtime.waitUntilIdle()
        #expect(fixture.center.requests.isEmpty)
    }

    @Test func startupPurgesOnlyOwnedLegacyNotifications() async throws {
        let f = Fixture()
        defer { f.clean() }
        try await f.center.add(f.request())
        try await f.center.add(UNNotificationRequest(identifier: "unrelated", content: UNMutableNotificationContent(), trigger: nil))
        f.runtime.start()
        await f.runtime.waitUntilIdle()
        #expect(Array(f.center.requests.keys) == ["unrelated"])
    }

    @Test func missingSharedKeyDoesNotBlockScheduleOrAcknowledgeCancellation() async throws {
        let f = Fixture()
        defer { f.clean() }
        f.transport.serverAuthoritySupported = true
        let id = UUID()
        let channel = String(repeating: "ab", count: 32)
        let runtime = NotificationDeliveryRuntime(center: f.center, defaults: f.defaults, transport: f.transport,
            enabled: { true }, systemHooks: false, resolveBatch: { _, _ in
                if f.transport.snapshots.isEmpty { throw URLError(.notConnectedToInternet) }
                return NotificationChannels(flows: [:], tasks: [id: channel])
            }, allowsChannel: { true })
        let date = Date.now
        runtime.updateTaskReminderStates([id: date], active: [])
        try await runtime.add(f.request())
        runtime.registerDeviceToken(Data([1]), environment: "production")
        await runtime.waitUntilIdle()
        #expect(f.transport.snapshots.last?.events.count == 1)
        #expect(f.transport.snapshots.last?.tasks?.isEmpty == true)
        #expect(runtime.retryDeadline != nil)
        #expect(f.center.requests.isEmpty)
        runtime.registerDeviceToken(Data([2]), environment: "production")
        await runtime.waitUntilIdle()
        #expect(f.transport.snapshots.last?.tasks?.first?.channel == channel)
        let count = f.transport.snapshots.count
        runtime.updateTaskReminderStates([id: date], active: [])
        await runtime.waitUntilIdle()
        #expect(f.transport.snapshots.count == count)
    }

    @Test func offlineCompletionSurvivesRelaunchUntilServerAcknowledges() async throws {
        let f = Fixture()
        defer { f.clean() }
        f.transport.serverAuthoritySupported = true
        f.transport.failsAlerts = true
        let session = UUID()
        let task = try #require(UUID(uuidString: String(f.identifier.dropFirst("task.reminder.".count))))
        let channel = String(repeating: "af", count: 32)
        func makeRuntime() -> NotificationDeliveryRuntime {
            NotificationDeliveryRuntime(center: f.center, defaults: f.defaults, transport: f.transport,
                enabled: { true }, systemHooks: false,
                resolveBatch: { _, _ in NotificationChannels(flows: [session: channel], tasks: [task: channel]) },
                allowsChannel: { true })
        }
        let runtime = makeRuntime()
        runtime.registerDeviceToken(Data([1]), environment: "production")
        try await runtime.add(f.request())
        runtime.updateTaskReminderStates([task: .now], active: [task])
        await runtime.waitUntilIdle()
        let scheduled = try #require(f.transport.snapshots.last)
        #expect(scheduled.tasks?.first?.identifier == scheduled.events.first?.identifier)
        #expect(scheduled.taskChanges == nil)
        runtime.updateTaskReminderStates([task: .now], active: [])
        runtime.endFlowAlerts(sessionID: session, runtime: .init(updatedAt: .now, revision: 3, mutationID: UUID()))
        await runtime.waitUntilIdle()
        #expect(runtime.scheduledTaskEvents.isEmpty)
        #expect(f.center.requests.isEmpty)
        f.transport.failsAlerts = false
        let restored = makeRuntime()
        restored.registerDeviceToken(Data([2]), environment: "production")
        await restored.waitUntilIdle()
        let sent = try #require(f.transport.snapshots.last)
        #expect(sent.events.isEmpty)
        #expect(sent.tasks?.first?.channel == channel)
        #expect(sent.tasks?.first?.identifier == nil)
        #expect(sent.endedFlows?.first?.sessionID == session)
        restored.registerDeviceToken(Data([3]), environment: "production")
        await restored.waitUntilIdle()
        #expect(f.transport.snapshots.last?.endedFlows?.isEmpty == true)
        #expect(f.transport.snapshots.last?.tasks?.isEmpty == true)
    }

    @Test func isolatedRuntimePreferenceCommandHasNoPersistentOrTransportEffects() async {
        let fixture = Fixture(enabled: false)
        defer { fixture.clean() }
        fixture.runtime.setRemoteEnabled(false)
        await fixture.runtime.waitUntilIdle()
        #expect(fixture.defaults.object(forKey: "notification.remote.enabled") == nil)
        #expect(fixture.transport.cancellationCount == 0)
        #expect(fixture.transport.revocationCount == 0)
    }

    @Test func foregroundPresentsEachVersionOnceAcrossLocalAndRemoteCallbacks() async throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        try await fixture.runtime.add(fixture.request())
        let local = try #require(fixture.runtime.scheduledTaskEvents.first).localRequest()
        #expect(fixture.center.requests.isEmpty)
        #expect(await fixture.runtime.receive(userInfo: local.content.userInfo))
        #expect(await fixture.runtime.shouldPresentRemote(userInfo: local.content.userInfo))
        #expect(!(await fixture.runtime.shouldPresentRemote(userInfo: local.content.userInfo)))
        #expect(!fixture.runtime.shouldPresentLocal(userInfo: local.content.userInfo))
    }

    @Test func newerEnrollmentRevisionRebasesRestoredClientBeforeReplacingSnapshot() async throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        fixture.transport.revision = Int64.max / 2
        fixture.runtime.registerDeviceToken(Data([1]), environment: "sandbox")
        await fixture.runtime.waitUntilIdle()
        #expect(fixture.transport.snapshots.first?.revision == fixture.transport.revision + 1)
        #expect(fixture.transport.snapshots.first?.events.isEmpty == true)
    }

    @Test func explicitCancellationInvalidatesPreviouslyReceivedVersion() async throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        try await fixture.runtime.add(fixture.request())
        let local = try #require(fixture.runtime.scheduledTaskEvents.first).localRequest()
        #expect(fixture.center.requests.isEmpty)
        #expect(await fixture.runtime.receive(userInfo: local.content.userInfo))
        fixture.runtime.removePending([fixture.identifier])
        await fixture.runtime.waitUntilIdle()
        #expect(!(await fixture.runtime.shouldPresentRemote(userInfo: local.content.userInfo)))
    }
}

@MainActor
private final class Fixture {
    let suite = "NotificationDeliveryRuntimeTests.\(UUID().uuidString)"
    let center = FakeDeliveryCenter()
    let transport = FakeRemoteTransport()
    let fireDate = Date.now.addingTimeInterval(3_600)
    let identifier = "task.reminder.\(UUID().uuidString)"
    let defaults: UserDefaults
    let runtime: NotificationDeliveryRuntime
    init(enabled: Bool = true, now: @escaping () -> Date = { .now }) {
        defaults = UserDefaults(suiteName: suite)!
        runtime = NotificationDeliveryRuntime(center: center, defaults: defaults, transport: transport,
                                              enabled: { enabled }, now: now, systemHooks: false, supportsLiveActivities: true)
    }
    func clean() { defaults.removePersistentDomain(forName: suite) }
    func boundary(token: String = String(repeating: "cd", count: 32), version: UUID = UUID()) -> RemoteLiveActivityBoundaryEvent {
        RemoteLiveActivityBoundaryEvent(activityID: "activity.fixture", token: token, environment: "sandbox",
            sessionID: UUID(), version: version, modeRawValue: "twentyFiveFive", status: "focus", timerKind: "focus",
            timerStartedAt: fireDate.addingTimeInterval(-25 * 60), plannedEndAt: fireDate)
    }
    func request(date: Date? = nil) -> UNNotificationRequest {
        let date = date ?? fireDate
        let content = UNMutableNotificationContent()
        content.title = "タスクの時間です"
        content.body = "Private task title"
        content.userInfo = ["taskReminderDate": date.timeIntervalSince1970]
        return UNNotificationRequest(identifier: identifier, content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: date.timeIntervalSinceNow, repeats: false))
    }
}

@MainActor
private final class FakeDeliveryCenter: NotificationDeliveryCenter {
    var requests: [String: UNNotificationRequest] = [:]
    func logicalRequest(_ id: String) -> UNNotificationRequest? {
        requests.values.first { $0.identifier == id || $0.content.userInfo["logical_identifier"] as? String == id }
    }
    func pending() async -> [UNNotificationRequest] { Array(requests.values) }
    func delivered() async -> [UNNotificationRequest] { [] }
    func add(_ request: UNNotificationRequest) async throws { requests[request.identifier] = request }
    func removePending(_ identifiers: [String]) { for id in identifiers { requests[id] = nil } }
    func removeDelivered(_ identifiers: [String]) {}
}

@MainActor
private final class FakeRemoteTransport: RemoteNotificationTransport {
    var ready = true
    var liveActivityReady = false
    var liveActivitySupported = false
    var flowModeSupported = false
    var flowAlertsSupported = false
    var serverAuthoritySupported = false
    var liveActivityRevision: Int64 = 0
    var liveActivitySnapshots: [RemoteLiveActivityBoundarySnapshot] = []
    var onLiveActivityReplace: (() -> Void)?
    var failsAlerts = false
    var failsLiveActivities = false
    var enrollmentCount = 0
    var enrollments: [(token: String, environment: String)] = []
    var snapshots: [RemoteNotificationSnapshot] = []
    var onReplace: (() -> Void)?
    var onReplaceAsync: (() async -> Void)?
    var revision: Int64 = 0
    var revocationCount = 0
    var cancellationCount = 0
    var renewalCount = 0
    var failsRevocation = false
    var replacement: FakeRemoteTransport?
    var onEnroll: (() -> Void)?
    func cancelPendingRequests() { cancellationCount += 1 }
    func renewed() throws -> any RemoteNotificationTransport {
        renewalCount += 1
        return replacement ?? FakeRemoteTransport()
    }
    func revoke() async throws {
        revocationCount += 1
        if failsRevocation { throw URLError(.notConnectedToInternet) }
    }
    func enroll(token: String, environment: String) async throws -> RemoteNotificationEnrollment {
        enrollmentCount += 1
        enrollments.append((token: token, environment: environment))
        onEnroll?()
        onEnroll = nil
        return RemoteNotificationEnrollment(ready: ready, revision: revision,
            liveActivityReady: liveActivityReady, liveActivityRevision: liveActivityRevision,
            liveActivitySupported: liveActivitySupported, flowModeSupported: flowModeSupported,
            flowAlertsSupported: flowAlertsSupported, serverAuthoritySupported: serverAuthoritySupported)
    }
    func replace(_ snapshot: RemoteNotificationSnapshot) async throws -> Bool {
        snapshots.append(snapshot)
        let callback = onReplace
        onReplace = nil
        callback?()
        let asyncCallback = onReplaceAsync
        onReplaceAsync = nil
        await asyncCallback?()
        if failsAlerts { throw URLError(.notConnectedToInternet) }
        return true
    }
    var modePublications: [RemoteFlowMode] = []
    func publishFlowMode(_ mode: RemoteFlowMode) async throws -> Bool {
        modePublications.append(mode)
        return true
    }
    func replaceLiveActivityBoundary(_ snapshot: RemoteLiveActivityBoundarySnapshot) async throws -> Bool {
        liveActivitySnapshots.append(snapshot)
        let callback = onLiveActivityReplace
        onLiveActivityReplace = nil
        callback?()
        if failsLiveActivities { throw URLError(.notConnectedToInternet) }
        liveActivityRevision = snapshot.revision
        return true
    }
}

@MainActor
private final class MutableClock { var date = Date.now }

private extension UNNotificationRequest {
    var fireDate: Date? {
        (trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() ??
        (trigger as? UNTimeIntervalNotificationTrigger)?.nextTriggerDate()
    }
}

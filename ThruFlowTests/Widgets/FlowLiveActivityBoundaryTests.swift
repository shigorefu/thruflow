import Foundation
import Testing
@testable import ThruFlow

@MainActor
struct FlowLiveActivityBoundaryTests {
    @Test func boundaryPolicyPreservesAdaptiveFocusButSupportsItsRest() {
        for mode in ["sprint", "twentyFiveFive", "fiftyTen"] {
            #expect(FlowLiveActivityBoundaryPolicy.supports(status: .focus, timerKind: .focus, modeRawValue: mode))
            #expect(FlowLiveActivityBoundaryPolicy.supports(status: .breakTime, timerKind: .breakTime, modeRawValue: mode))
        }
        #expect(!FlowLiveActivityBoundaryPolicy.supports(status: .focus, timerKind: .focus, modeRawValue: "adaptive"))
        #expect(FlowLiveActivityBoundaryPolicy.supports(status: .breakTime, timerKind: .breakTime, modeRawValue: "adaptive"))
        #expect(!FlowLiveActivityBoundaryPolicy.supports(status: .paused, timerKind: .focus, modeRawValue: "sprint"))
        #expect(!FlowLiveActivityBoundaryPolicy.supports(status: .focus, timerKind: .breakTime, modeRawValue: "sprint"))
        #expect(!FlowLiveActivityBoundaryPolicy.supports(status: .focus, timerKind: .focus, modeRawValue: "futureMode"))
    }

    @Test func clockRefreshKeepsVersionButTimerAndContextChangesInvalidateIt() {
        let content = fixture()
        var refreshed = content
        refreshed.remainingSeconds -= 30
        refreshed.progress = 0.9
        refreshed.updatedAt = refreshed.updatedAt.addingTimeInterval(30)
        #expect(content.hasSamePresentationIdentity(as: refreshed))

        refreshed.status = .paused
        #expect(!content.hasSamePresentationIdentity(as: refreshed))
        refreshed = content
        refreshed.plannedEndAt = refreshed.plannedEndAt.addingTimeInterval(300)
        #expect(!content.hasSamePresentationIdentity(as: refreshed))
        refreshed = content
        refreshed.taskTitle = "Changed locally"
        #expect(!content.hasSamePresentationIdentity(as: refreshed))
        refreshed = content
        refreshed.sessionID = UUID()
        #expect(!content.hasSamePresentationIdentity(as: refreshed))
    }

    @Test func delayedBoundaryCannotOverrideNewerLocalVersionOrPause() {
        let version = UUID()
        let end = fixture().plannedEndAt
        func shows(_ source: UUID?, _ local: UUID?, status: FlowLiveActivityStatus = .focus,
                   mode: String = "sprint", kind: FlowLiveActivityTimerKind = .focus,
                   boundary: Bool = true, stale: Bool = false, now: Date? = nil) -> Bool {
            FlowLiveActivityBoundaryPolicy.showsOvertime(
                sourceVersion: source, localVersion: local,
                isBoundaryUpdate: boundary, isStale: stale,
                status: status, timerKind: kind, modeRawValue: mode,
                plannedEndAt: end, now: now ?? end.addingTimeInterval(75)
            )
        }
        #expect(shows(version, version))
        #expect(!shows(version, UUID()))
        #expect(!shows(nil, nil))
        #expect(!shows(version, version, status: .paused))
        #expect(!shows(version, version, mode: "adaptive"))
        #expect(shows(version, version, status: .breakTime, mode: "adaptive", kind: .breakTime))
        #expect(!shows(version, version, now: end))
        #expect(!shows(version, version, boundary: false))
        #expect(shows(version, version, boundary: false, stale: true))
        #expect(FlowLiveActivityFormatter.timeText(seconds: -75, allowsOvertime: true) == "+01:15")
    }

    @Test func remoteModeRequiresCurrentRegistrationAndNonObsoleteRuntime() {
        let now = Date.now
        let registration = UUID()
        let prior = FlowActivityRuntimeStamp(updatedAt: now, revision: 4, mutationID: UUID())
        let latest = FlowActivityRuntimeStamp(updatedAt: now, revision: 5, mutationID: UUID())
        #expect(latest.canUpdate(prior, registration: registration, localRegistration: registration))
        #expect(latest.canUpdate(latest, registration: registration, localRegistration: registration))
        #expect(!prior.canUpdate(latest, registration: registration, localRegistration: registration))
        #expect(!latest.canUpdate(prior, registration: registration, localRegistration: UUID()))
        #expect(!latest.canUpdate(prior, registration: nil, localRegistration: nil))
        #expect(!latest.canUpdate(nil, registration: registration, localRegistration: registration))
    }

    private func fixture() -> FlowLiveActivityContent {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        return FlowLiveActivityContent(
            sessionID: UUID(), taskEmoji: "📚", taskTitle: "Local task",
            areaEmoji: "📚", areaName: "Local area", areaColorHex: "#007AFF",
            modeRawValue: "sprint", modeName: "Sprint", status: .focus, timerKind: .focus,
            timerStartedAt: start, plannedEndAt: start.addingTimeInterval(12 * 60),
            remainingSeconds: 12 * 60, progress: 0, updatedAt: start
        )
    }
}

//
//  LiveActivityService.swift
//  ThruFlow
//
//

import Foundation

enum FlowLiveActivityStatus: String, Codable, Equatable, Hashable {
    case focus
    case breakTime
    case paused
}

enum FlowLiveActivityTimerKind: String, Codable, Equatable, Hashable {
    case focus
    case breakTime
}

enum FlowLiveActivityProgressSurface: Equatable, Sendable {
    case standard
    case minimal

    nonisolated func countsDown(timerKind: FlowLiveActivityTimerKind) -> Bool {
        timerKind == .breakTime
    }
}

enum FlowLiveActivityBoundaryPolicy {
    nonisolated static func showsOvertime(
        sourceVersion: UUID?, localVersion: UUID?,
        isBoundaryUpdate: Bool, isStale: Bool,
        status: FlowLiveActivityStatus, timerKind: FlowLiveActivityTimerKind,
        modeRawValue: String, plannedEndAt: Date, now: Date
    ) -> Bool {
        sourceVersion != nil && sourceVersion == localVersion
            && (isBoundaryUpdate || isStale)
            && supports(status: status, timerKind: timerKind, modeRawValue: modeRawValue)
            && now >= plannedEndAt.addingTimeInterval(1)
    }

    nonisolated static func supports(
        status: FlowLiveActivityStatus,
        timerKind: FlowLiveActivityTimerKind,
        modeRawValue: String
    ) -> Bool {
        switch (status, timerKind, modeRawValue) {
        case (.breakTime, .breakTime, "sprint"),
             (.breakTime, .breakTime, "twentyFiveFive"),
             (.breakTime, .breakTime, "fiftyTen"),
             (.breakTime, .breakTime, "adaptive"),
             (.focus, .focus, "sprint"),
             (.focus, .focus, "twentyFiveFive"),
             (.focus, .focus, "fiftyTen"):
            true
        default:
            false
        }
    }
}

/// The same ordering used to reconcile persisted FlowSession edits, available to the widget extension.
nonisolated struct FlowActivityRuntimeStamp: Codable, Comparable, Hashable, Sendable {
    let updatedAt: Date
    let revision: Int
    let mutationID: UUID

    func canUpdate(_ local: Self?, registration: UUID?, localRegistration: UUID?) -> Bool {
        guard let local, let registration, registration == localRegistration else { return false }
        return self >= local
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt < rhs.updatedAt }
        if lhs.revision != rhs.revision { return lhs.revision < rhs.revision }
        return lhs.mutationID.uuidString < rhs.mutationID.uuidString
    }
}

struct FlowLiveActivityContent: Equatable {
    var sessionID: UUID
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

    var runtime: FlowActivityRuntimeStamp? = nil

    /// A server boundary is a presentation update, never an adaptive focus transition.
    var supportsRemoteBoundary: Bool {
        FlowLiveActivityBoundaryPolicy.supports(status: status, timerKind: timerKind, modeRawValue: modeRawValue)
    }

    /// Clock-derived values do not create a new transport version every time the app refreshes.
    func hasSamePresentationIdentity(as other: Self) -> Bool {
        sessionID == other.sessionID
            && taskEmoji == other.taskEmoji && taskTitle == other.taskTitle
            && areaEmoji == other.areaEmoji && areaName == other.areaName
            && areaColorHex == other.areaColorHex
            && modeRawValue == other.modeRawValue && modeName == other.modeName
            && status == other.status && timerKind == other.timerKind
            && timerStartedAt == other.timerStartedAt && plannedEndAt == other.plannedEndAt
    }
}

@MainActor
protocol LiveActivityService {
    func start(content: FlowLiveActivityContent)
    func update(content: FlowLiveActivityContent)
    func end()
}

@MainActor
struct NoopLiveActivityService: LiveActivityService {
    func start(content: FlowLiveActivityContent) {}
    func update(content: FlowLiveActivityContent) {}
    func end() {}
}

enum FlowLiveActivityFormatter {
    nonisolated static func timeText(
        seconds: Int,
        allowsOvertime: Bool = false
    ) -> String {
        if allowsOvertime, seconds < 0 {
            let overtimeSeconds = abs(seconds)
            return String(format: "+%02d:%02d", overtimeSeconds / 60, overtimeSeconds % 60)
        }

        let clampedSeconds = max(0, seconds)
        return String(format: "%02d:%02d", clampedSeconds / 60, clampedSeconds % 60)
    }
}

enum FlowLiveActivityPresentation {
    nonisolated static func emoji(
        taskEmoji: String,
        timerKind: FlowLiveActivityTimerKind
    ) -> String {
        timerKind == .breakTime ? "☕️" : taskEmoji
    }

    nonisolated static func title(
        taskTitle: String,
        timerKind: FlowLiveActivityTimerKind
    ) -> String {
        timerKind == .breakTime ? String(localized: "休憩") : taskTitle
    }

    nonisolated static func areaName(
        _ areaName: String,
        timerKind: FlowLiveActivityTimerKind
    ) -> String {
        timerKind == .breakTime ? "" : areaName
    }
}

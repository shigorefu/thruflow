#if os(macOS) || os(iOS)
import Foundation
import SwiftData

@ModelActor
actor TogglExportDataActor {
    nonisolated static func candidates(
        container: ModelContainer, configuration: TogglConfiguration,
        deviceID: String, capturedSessionIDs: Set<UUID>, now: Date
    ) async throws -> [TogglExportJob] {
        try await Task.detached(priority: .utility) {
            let reader = TogglExportDataActor(modelContainer: container)
            return try await reader.candidates(configuration: configuration, deviceID: deviceID,
                                               capturedSessionIDs: capturedSessionIDs, now: now)
        }.value
    }

    func candidates(configuration: TogglConfiguration, deviceID: String,
                    capturedSessionIDs: Set<UUID>, now: Date) throws -> [TogglExportJob] {
        let since = configuration.enabledAt ?? now
        let completed = FlowSessionStatus.completed.rawValue
        let descriptor = FetchDescriptor<FlowSession>(predicate: #Predicate {
            $0.recordingDeviceID == deviceID && $0.createdAt >= since && $0.statusRawValue == completed
        })
        // Filter scalar identity before loading any segment/Task/Area relationship.
        let sessions = try modelContext.fetch(descriptor).filter { !capturedSessionIDs.contains($0.id) }
        return TogglExportBuilder().jobs(sessions: sessions, configuration: configuration, deviceID: deviceID, now: now)
    }

    nonisolated static func status(sessionID: UUID, container: ModelContainer) async throws -> String? {
        try await Task.detached(priority: .utility) {
            let reader = TogglExportDataActor(modelContainer: container)
            return try await reader.status(sessionID: sessionID)
        }.value
    }

    func status(sessionID: UUID) throws -> String? {
        try modelContext.fetch(FetchDescriptor<FlowSession>(predicate: #Predicate { $0.id == sessionID })).first?.statusRawValue
    }
}
#endif

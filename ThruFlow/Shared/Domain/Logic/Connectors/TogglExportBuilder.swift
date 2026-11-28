import Foundation

nonisolated struct TogglExportBuilder {
    func jobs(sessions: [FlowSession], configuration: TogglConfiguration, deviceID: String, now: Date) -> [TogglExportJob] {
        guard configuration.isEnabled, let since = configuration.enabledAt,
              let workspace = configuration.workspaceID else { return [] }
        var result: [TogglExportJob] = []
        for session in sessions {
            let focusSeconds = session.actualFocusDurationSeconds ?? session.endedAt.map {
                min(session.plannedFocusDurationSeconds, max(0, Int($0.timeIntervalSince(session.startedAt)) - session.accumulatedPauseDurationSeconds))
            } ?? 0
            guard session.recordingDeviceID == deviceID, session.statusRawValue == FlowSessionStatus.completed.rawValue,
                  session.createdAt >= since, session.startedAt >= since,
                  let end = session.endedAt, end <= now,
                  focusSeconds > 0 else { continue }
            let segments = session.segments ?? []
            // Every newly started Flow has segments. An empty relationship may be incomplete CloudKit delivery.
            guard !segments.isEmpty,
                  segments.allSatisfy({ $0.endedAt != nil && $0.endFocusSeconds != nil }),
                  segments.reduce(0, { $0 + max(0, ($1.endFocusSeconds ?? $1.startFocusSeconds) - $1.startFocusSeconds) }) == focusSeconds else { continue }
            for segment in segments {
                append(id: segment.id, session: session, area: segment.direction, todo: segment.todo,
                       start: segment.startedAt, end: segment.endedAt!, seconds: max(0, (segment.endFocusSeconds ?? segment.startFocusSeconds) - segment.startFocusSeconds))
            }
        }
        return result.sorted { $0.payload.start < $1.payload.start }

        func append(id: UUID, session: FlowSession, area: Area?, todo: Todo?, start: Date, end: Date, seconds: Int) {
            guard seconds > 0, end > start, seconds <= Int(end.timeIntervalSince(start)) + 1,
                  let area, let project = configuration.areaProjects[area.id.uuidString] else { return }
            let title: String
            if let todo {
                let trimmed = todo.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let name = todo.direction?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                title = !trimmed.isEmpty ? trimmed : (!name.isEmpty ? "(\(name))" : String(localized: "(その他)"))
            } else { title = area.name }
            let payload = TogglTimePayload(workspace_id: workspace, project_id: project,
                                           description: title, start: ISO8601DateFormatter().string(from: start), duration: seconds)
            result.append(TogglExportJob(id: configuration.account.id + "/" + session.id.uuidString + "/" + id.uuidString,
                                        accountID: configuration.account.id, deviceID: deviceID, sessionID: session.id, payload: payload))
        }
    }
}

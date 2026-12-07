import Foundation

/// A metadata-only boundary projection. User-authored labels never cross this transport.
/// Date's default Codable representation is seconds since 2001, matching ActivityKit ContentState.
nonisolated struct RemoteLiveActivityBoundaryEvent: Codable, Equatable, Sendable {
    let activityID: String
    let token: String
    let environment: String
    let sessionID: UUID
    let version: UUID
    let modeRawValue: String
    let status: String
    let timerKind: String
    let timerStartedAt: Date
    let plannedEndAt: Date
}

/// Independent from the ordinary alert snapshot: null explicitly cancels the boundary.
nonisolated struct RemoteLiveActivityBoundarySnapshot: Codable, Equatable, Sendable {
    var revision: Int64
    var event: RemoteLiveActivityBoundaryEvent?

    private enum CodingKeys: String, CodingKey { case revision, event }

    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(revision, forKey: .revision)
        try values.encode(event, forKey: .event)
    }
}

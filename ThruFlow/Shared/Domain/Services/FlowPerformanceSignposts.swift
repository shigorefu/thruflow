import os

/// Sparse semantic markers; no recurring sampling or user-authored metadata.
nonisolated enum FlowPerformanceSignposts {
    static let signposter = OSSignposter(
        subsystem: "com.shigorefu.thruflow.performance",
        category: .pointsOfInterest
    )
}

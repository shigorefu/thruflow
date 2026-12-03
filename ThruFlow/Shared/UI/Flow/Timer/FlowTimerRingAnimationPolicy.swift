import Foundation

/// Mac clock ticks render directly. A mode change keeps the established ring
/// transition, including a clock tick that arrives before it has finished.
struct FlowTimerRingAnimationPolicy {
    static let transitionDuration: TimeInterval = 0.38
    private var observedMode: FlowMode?
    private var transitionDeadline: TimeInterval?

    mutating func observe(mode: FlowMode?, at uptime: TimeInterval) {
        guard observedMode != mode else { return }
        transitionDeadline = observedMode != nil && mode != nil
            ? uptime + Self.transitionDuration : nil
        observedMode = mode
    }

    func animatesProgress(mode: FlowMode?, at uptime: TimeInterval) -> Bool {
        // Unchanged default for other platform and presentation-only callers.
        guard let mode else { return true }
        guard let observedMode else { return false }
        return mode != observedMode || transitionDeadline.map { uptime < $0 } == true
    }
}

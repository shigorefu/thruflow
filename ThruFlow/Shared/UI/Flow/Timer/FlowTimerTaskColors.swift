#if os(macOS) || os(iOS)
import SwiftUI

/// A value snapshot survives replacement of the dial by a memo or a suspended
/// timeline. No model lookup is needed on clock ticks or animation frames.
struct FlowTimerTaskColor: Hashable {
    let sessionID: UUID
    let taskID: UUID?
    let areaID: UUID?
    let hex: String

    func follows(_ previous: Self) -> Bool {
        sessionID == previous.sessionID && (taskID != previous.taskID || areaID != previous.areaID)
    }
}

private struct TaskColorChange: Equatable {
    let from: FlowTimerTaskColor
    let to: FlowTimerTaskColor
    static let duration = 1.05
}

private extension EnvironmentValues {
    @Entry var timerColorChange: TaskColorChange? = nil
}

extension View {
    func flowTimerTaskColors(isVisible: Bool) -> some View {
        modifier(FlowTimerTaskColors(isVisible: isVisible))
    }
}

private struct FlowTimerTaskColors: ViewModifier {
    @EnvironmentObject private var flow: ActiveFlowStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var previous: FlowTimerTaskColor?
    @State private var change: TaskColorChange?
    let isVisible: Bool

    private var current: FlowTimerTaskColor? {
        guard isVisible, let session = flow.activeSession, !flow.isBreakPhase,
              flow.phase == .focusing || flow.phase == .paused else { return nil }
        return FlowTimerTaskColor(sessionID: session.id, taskID: session.todo?.id,
                                  areaID: session.area?.id, hex: session.area?.colorHex ?? "#007AFF")
    }

    func body(content: Content) -> some View {
        content
            .environment(\.timerColorChange, reduceMotion || !isVisible ? nil : change)
            .onChange(of: current, initial: true) { _, next in
                // The iPhone picker temporarily suspends the dial. Compare
                // the selection when it returns, after a possible memo.
                guard isVisible else {
                    change = nil
                    return
                }
                if !reduceMotion, let previous, let next, next.follows(previous) {
                    change = TaskColorChange(from: previous, to: next)
                } else {
                    change = nil
                }
                previous = next
            }
            .task(id: change) {
                guard let currentChange = change else { return }
                do { try await Task.sleep(for: .seconds(TaskColorChange.duration)) }
                catch { return }
                if change == currentChange { change = nil }
            }
    }
}

struct FlowTimerColorWave: View {
    @Environment(\.timerColorChange) private var change
    @State private var sweep = false
    let lineWidth: CGFloat
    let latestSlice: FlowTimerRingSlice?

    var body: some View {
        if let change {
            let old = Color(hex: change.from.hex)
            let new = Color(hex: change.to.hex)
            Circle()
                .stroke(
                    AngularGradient(colors: [
                        old, old.mix(with: new, by: 0.5), new,
                        new.mix(with: .white, by: 0.46), new, new.opacity(0), old.opacity(0), old
                    ], center: .center),
                    lineWidth: lineWidth
                )
                .shadow(color: new.opacity(0.55), radius: 6)
                .keyframeAnimator(initialValue: 0.0, trigger: sweep) { ring, fraction in
                    ZStack {
                        // A first-minute transfer can recolor the entire current
                        // segment. Fade its old tint without covering earlier work.
                        if change.from.hex != change.to.hex, let latestSlice,
                           latestSlice.colorHex == change.to.hex, latestSlice.start < 1 {
                            Circle()
                                .trim(from: latestSlice.start, to: min(1, latestSlice.end))
                                .stroke(old, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                                .opacity(max(0, 1 - 1.5 * fraction))
                        }
                        ring.rotationEffect(.degrees(-225 + 290 * fraction))
                            .opacity(0.52 * sin(.pi * fraction))
                    }
                } keyframes: { _ in
                    MoveKeyframe(0)
                    CubicKeyframe(1, duration: TaskColorChange.duration)
                }
                .onChange(of: change, initial: true) { sweep.toggle() }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}
#endif

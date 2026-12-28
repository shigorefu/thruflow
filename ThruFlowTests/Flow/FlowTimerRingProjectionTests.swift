import Foundation
import Testing
@testable import ThruFlow

@MainActor
struct FlowTimerRingProjectionTests {
    @Test func blendedStopsKeepAVisibleCoreAndRespectTheOriginalBoundary() {
        let left = FlowTimerRingSlice(start: 0, end: 0.3, colorHex: "#007AFF")
        let right = FlowTimerRingSlice(start: 0.3, end: 0.9, colorHex: "#FF9500")
        #expect(FlowTimerRingBlend.halfWidth(left, right) == 0.025)
        let brief = FlowTimerRingSlice(start: 0.3, end: 0.301, colorHex: "#FF9500")
        let last = FlowTimerRingSlice(start: 0.301, end: 1.2, colorHex: "#007AFF")
        let leading = FlowTimerRingBlend.halfWidth(left, brief)
        let trailing = FlowTimerRingBlend.halfWidth(brief, last)
        #expect(leading > 0 && trailing > 0)
        #expect(brief.start + leading < brief.end - trailing)
        #expect(FlowTimerRingBlend.halfWidth(left, last) == 0)
        #expect(FlowTimerRingBlend.halfWidth(left, .init(start: left.end, end: 1, colorHex: left.colorHex)) == 0)
    }

    @Test func shimmerOnlyFollowsAContextSwitchInsideOneSession() {
        let session = UUID()
        let area = UUID()
        let first = FlowTimerTaskColor(sessionID: session, taskID: UUID(), areaID: area, hex: "#007AFF")
        #expect(!first.follows(first))
        #expect(FlowTimerTaskColor(sessionID: session, taskID: UUID(), areaID: area, hex: first.hex).follows(first))
        #expect(FlowTimerTaskColor(sessionID: session, taskID: nil, areaID: UUID(), hex: "#FF9500").follows(first))
        #expect(!FlowTimerTaskColor(sessionID: UUID(), taskID: UUID(), areaID: area, hex: first.hex).follows(first))
    }

    @Test func switchingModePreservesColorTopologyBeyondSprintBoundary() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let blue = Area(name: "Study", type: .neutral, colorHex: "#007AFF")
        let green = Area(name: "Work", type: .neutral, colorHex: "#34C759")
        let session = FlowSession(
            area: green, mode: .twentyFiveFive, startedAt: start,
            plannedEndAt: start.addingTimeInterval(1500),
            plannedFocusDurationSeconds: 1500, plannedBreakDurationSeconds: 300
        )
        let first = FlowSegment(session: session, area: blue, todo: nil, startedAt: start, startFocusSeconds: 0)
        first.close(at: start.addingTimeInterval(800), totalFocusSeconds: 800)
        let second = FlowSegment(session: session, area: green, todo: nil, startedAt: start.addingTimeInterval(800), startFocusSeconds: 800)
        session.resolvedSegments = [second, first]
        let projection = FlowTimerRingProjection()
        for mode in [FlowMode.sprint, .twentyFiveFive, .fiftyTen] {
            let duration = Double(mode.initialFocusDurationSeconds)
            let slices = projection.slices(session: session, plannedSeconds: Int(duration), focusedSeconds: 1000)
            #expect(slices == [
                FlowTimerRingSlice(start: 0, end: 800 / duration, colorHex: blue.colorHex),
                FlowTimerRingSlice(start: 800 / duration, end: 1000 / duration, colorHex: green.colorHex)
            ])
            // The renderer can animate both colors continuously even when the
            // destination duration puts an entire segment beyond the visible arc.
            #expect(slices.count == 2)
        }
    }
}

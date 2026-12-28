import Foundation
import SwiftUI
import Testing
@testable import ThruFlow

@MainActor
struct FlowPresentationCadenceTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func transportObservesOnlyTheCurrentOvertimeBoundary() {
        let engine = FlowTimerEngine()
        let running = engine.start(mode: .twentyFiveFive, now: start)
        let now = start.addingTimeInterval(5)
        let extended = engine.seekForward(running, now: now)
        let paused = engine.pause(extended, now: now)

        func dates(_ state: FlowTimerState?, from date: Date) -> [Date] {
            let schedule = FlowPlayerSchedule.overtime(for: state, revision: start)
            return Array(schedule.entries(from: date, mode: .normal).prefix(3))
        }

        #expect(dates(nil, from: now) == [now])
        #expect(dates(running, from: now) == [now, running.plannedEndAt])
        #expect(dates(extended, from: now) == [now, running.plannedEndAt.addingTimeInterval(300)])
        #expect(dates(paused, from: now) == [now])
        #expect(dates(extended, from: extended.plannedEndAt) == [extended.plannedEndAt])
    }

    @Test func clockIdentityRestartsAfterHiddenOrPausedScheduleExhaustion() {
        let engine = FlowTimerEngine()
        let running = engine.start(mode: .twentyFiveFive, now: start)
        let visible = FlowPlayerSchedule.display(for: running)
        let hidden = FlowPlayerSchedule.display(for: running, active: false)
        #expect(visible.restartID != hidden.restartID)
        #expect(FlowPlayerSchedule.display(for: running).restartID == visible.restartID)
        let paused = engine.pause(running, now: start.addingTimeInterval(10))
        #expect(FlowPlayerSchedule.display(for: paused).restartID != visible.restartID)
        let resumed = engine.resume(paused, now: start.addingTimeInterval(30))
        #expect(FlowPlayerSchedule.display(for: resumed).restartID == visible.restartID)
        // A running mode transition keeps the dial identity and ring animation.
        let deep = engine.start(mode: .fiftyTen, now: start)
        #expect(FlowPlayerSchedule.display(for: deep).restartID == visible.restartID)
        let boundary = FlowPlayerSchedule.overtime(for: running, revision: start)
        #expect(boundary.restartID != FlowPlayerSchedule.overtime(for: deep, revision: start).restartID)
        #expect(boundary.restartID != FlowPlayerSchedule.overtime(for: running,
            revision: start.addingTimeInterval(1)).restartID)
    }

    @Test func hiddenPresentationDoesNotScheduleSecondsOrOvertimeWakeups() {
        let state = FlowTimerEngine().start(mode: .twentyFiveFive, now: start)
        let display = FlowPlayerSchedule.display(for: state, active: false)
        let overtime = FlowPlayerSchedule.overtime(for: state, revision: start, active: false)
        #expect(Array(display.entries(from: start, mode: .normal).prefix(3)) == [start])
        #expect(Array(overtime.entries(from: start, mode: .normal).prefix(3)) == [start])
        let day = FlowPlayerSchedule.suspended(revision: start)
        #expect(Array(day.entries(from: start, mode: .normal).prefix(3)) == [start])
    }

    @Test func visiblePresentationResumesFromCurrentDateWithoutReplayingHiddenTicks() {
        let state = FlowTimerEngine().start(mode: .twentyFiveFive, now: start)
        let resumedAt = start.addingTimeInterval(300)
        let schedule = FlowPlayerSchedule.display(for: state)
        #expect(Array(schedule.entries(from: resumedAt, mode: .normal).prefix(2)) == [
            resumedAt, resumedAt.addingTimeInterval(1)
        ])
        #expect(FlowTimerEngine().remainingSeconds(for: state, now: resumedAt) == 1200)
        let paused = FlowTimerEngine().pause(state, now: resumedAt)
        #expect(Array(FlowPlayerSchedule.display(for: paused).entries(from: resumedAt, mode: .normal).prefix(2)) == [resumedAt])
    }

    @Test func semanticDeadlineIsIndependentOfRenderingAndTracksStateChanges() {
        let engine = FlowTimerEngine()
        let focus = engine.start(mode: .twentyFiveFive, now: start)
        #expect(ActiveFlowStore.runtimeDeadline(for: focus) == focus.plannedEndAt.addingTimeInterval(1))
        let paused = engine.pause(focus, now: start.addingTimeInterval(10))
        #expect(ActiveFlowStore.runtimeDeadline(for: paused) == nil)
        let resumed = engine.resume(paused, now: start.addingTimeInterval(40))
        #expect(ActiveFlowStore.runtimeDeadline(for: resumed) == focus.plannedEndAt.addingTimeInterval(31))
        let sought = engine.seekForward(resumed, now: start.addingTimeInterval(50))
        #expect(ActiveFlowStore.runtimeDeadline(for: sought) == resumed.plannedEndAt.addingTimeInterval(301))
        let adaptive = engine.start(mode: .adaptive, now: start)
        #expect(ActiveFlowStore.runtimeDeadline(for: adaptive) == adaptive.plannedEndAt)
        let advanced = engine.advanceIfNeeded(adaptive, now: adaptive.plannedEndAt)
        #expect(advanced.phase == .awaitingExtensionDecision)
        #expect(ActiveFlowStore.runtimeDeadline(for: advanced) == adaptive.plannedEndAt.addingTimeInterval(1))
        #expect(ActiveFlowStore.runtimeDeadline(for: nil) == nil)
        #expect(ActiveFlowStore.runtimeDeadline(for: engine.finish(focus, now: start.addingTimeInterval(60))) == nil)
    }
}

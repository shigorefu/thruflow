#if os(macOS)
import AppKit
import QuartzCore
import Foundation
import SwiftUI
import SwiftData
import Testing
@testable import ThruFlow

@MainActor
struct MacFlowTimelineTests {
    @Test func planChangesReuseInputWhilePauseAndElapsedAnchorsInvalidate() {
        let engine = FlowTimerEngine()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let original = engine.start(mode: .twentyFiveFive, now: start)
        let revision = MacFlowDashboardRuntimeRevision(original)
        for mode in FlowMode.allCases {
            let changed = engine.changeMode(mode, for: original)
            #expect(MacFlowDashboardRuntimeRevision(changed) == revision)
        }
        let paused = engine.pause(original, now: start.addingTimeInterval(100))
        #expect(MacFlowDashboardRuntimeRevision(paused) != revision)
        let resumed = engine.resume(paused, now: start.addingTimeInterval(200))
        #expect(MacFlowDashboardRuntimeRevision(resumed) != revision)
        #expect(MacFlowDashboardRuntimeRevision(nil) != revision)
    }

    @Test func freshFocusShellUsesRealIdentityWithoutAddingCreditedTime() throws {
        let schema = Schema([Area.self, Project.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self])
        let container = try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        ])
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let state = FlowTimerEngine().start(mode: .twentyFiveFive, now: start)
        let area = Area(name: "Study", type: .neutral)
        let session = FlowSession(area: area, mode: state.mode, startedAt: start,
                                  plannedEndAt: state.plannedEndAt,
                                  plannedFocusDurationSeconds: state.plannedFocusDurationSeconds,
                                  plannedBreakDurationSeconds: state.plannedBreakDurationSeconds)
        container.mainContext.insert(area)
        container.mainContext.insert(session)
        let empty = MacFlowDashboardCards.Timeline(segments: [], breaks: [], seriesSpans: [], sessionGroups: [])
        let now = start.addingTimeInterval(1)
        let shell = empty.presentingActiveFocus(session: session, timerState: state, now: now,
                                               calendar: .current, dayBoundary: AppDayBoundary(hour: 0))
        #expect(shell.sessionGroups.map(\.id) == [session.id])
        #expect(shell.segments.map(\.id) == [session.id])
        #expect(shell.segments.first?.focusSeconds == 0)
        #expect(shell.seriesSpans.isEmpty)
        let repeated = shell.presentingActiveFocus(session: session, timerState: state, now: now,
                                                  calendar: .current, dayBoundary: AppDayBoundary(hour: 0))
        #expect(repeated.sessionGroups.count == 1)
        var rest = state
        rest.phase = .breakTime
        #expect(empty.presentingActiveFocus(session: session, timerState: rest, now: now,
                                           calendar: .current, dayBoundary: AppDayBoundary(hour: 0)).segments.isEmpty)
        #expect(empty.presentingActiveFocus(session: session, timerState: state, now: now.addingTimeInterval(172800),
                                           calendar: .current, dayBoundary: AppDayBoundary(hour: 0)).segments.isEmpty)
        let cachedActiveGroup = try #require(shell.sessionGroups.first)
        #expect(timelineRetainsSessionGroup(cachedActiveGroup, runtimeSessionID: session.id))
        #expect(!timelineRetainsSessionGroup(cachedActiveGroup, runtimeSessionID: nil))
        session.endedAt = now
        #expect(timelineRetainsSessionGroup(cachedActiveGroup, runtimeSessionID: nil))
        container.mainContext.delete(session)
        #expect(!timelineRetainsSessionGroup(cachedActiveGroup, runtimeSessionID: nil))
    }

    @Test func semanticTimelineClockStopsHiddenAndUsesSecondsOnlyInOvertime() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let state = FlowTimerEngine().start(mode: .twentyFiveFive, now: start)
        let visible = FlowDashboardTimelineSchedule(isVisible: true, showsPlannedEnd: true, timerState: state)
        #expect(Array(visible.entries(from: start, mode: .normal).prefix(3)) == [
            start, start.addingTimeInterval(60), start.addingTimeInterval(120)
        ])
        let hidden = FlowDashboardTimelineSchedule(isVisible: false, showsPlannedEnd: true, timerState: state)
        #expect(Array(hidden.entries(from: start, mode: .normal)) == [start])
        let lastSecond = state.plannedEndAt.addingTimeInterval(-1)
        #expect(Array(visible.entries(from: lastSecond, mode: .normal).prefix(3)) == [
            lastSecond, state.plannedEndAt, state.plannedEndAt.addingTimeInterval(1)
        ])
        let elapsedOnly = FlowDashboardTimelineSchedule(isVisible: true, showsPlannedEnd: false, timerState: state)
        #expect(Array(elapsedOnly.entries(from: state.plannedEndAt, mode: .normal).prefix(2)) == [
            state.plannedEndAt, state.plannedEndAt.addingTimeInterval(60)
        ])
    }

    @Test func nativeBarsUseAbsoluteOriginsAndIndependentRecordedCapsules() {
        let view = TimelineBarsNativeView(frame: CGRect(x: 0, y: 0, width: 500, height: 18))
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer {
            view.stop()
            window.contentView = nil
            window.close()
        }
        view.layoutSubtreeIfNeeded()
        view.update(bars: [], reduceMotion: false, isDark: false)
        var bar = TimelineLayerBar(id: "active", x: 86, width: 65, recordedWidth: 8,
                                   color: .red, shadowOpacity: 0.55,
                                   segments: [TimelineLayerSegment(x: 0, width: 8, color: .red)])
        view.update(bars: [bar], reduceMotion: false, isDark: false)
        let root = view.layer!.sublayers!.first!
        let planned = root.sublayers![0]
        let recorded = root.sublayers![1]
        #expect(root.position.x == 86)
        #expect(root.bounds.width == 65)
        #expect(planned.bounds.width == 65)
        #expect(recorded.bounds.width == 8)
        #expect(planned.cornerRadius == 9 && recorded.cornerRadius == 9)
        #expect(planned.masksToBounds && recorded.masksToBounds)
        #expect(!root.masksToBounds)
        #expect((planned.animation(forKey: "bounds") as? CABasicAnimation)?.duration == 1)
        #expect(((planned.animation(forKey: "bounds") as? CABasicAnimation)?.fromValue as? NSValue)?.rectValue.height == 18)
        bar.width = 269
        view.update(bars: [bar], reduceMotion: false, isDark: false)
        #expect(root.position.x == 86 && planned.bounds.width == 269)
        bar.width = 65
        view.update(bars: [bar], reduceMotion: false, isDark: false)
        #expect(root.position.x == 86 && planned.bounds.width == 65)
        bar.width = 30
        bar.recordedWidth = 30
        bar.plannedOpacity = 0
        bar.segments = [TimelineLayerSegment(x: 0, width: 10, color: .red),
                        TimelineLayerSegment(x: 20, width: 10, color: .blue)]
        view.update(bars: [bar], reduceMotion: false, isDark: false)
        #expect(planned.opacity == 0)
        #expect((planned.animation(forKey: "opacity") as? CABasicAnimation)?.duration == 1)
        #expect(((planned.animation(forKey: "opacity") as? CABasicAnimation)?.fromValue as? NSNumber)?.floatValue == 1)
        view.update(bars: [bar], reduceMotion: true, isDark: false)
        #expect(planned.animationKeys() == nil)
        #expect(planned.opacity == 0)
        #expect(recorded.sublayers?.count == 2)
        #expect(recorded.sublayers?[0].frame.maxX == 10)
        #expect(recorded.sublayers?[1].frame.minX == 20)
        view.update(bars: [], reduceMotion: true, isDark: false)
        #expect(view.layer?.sublayers?.isEmpty != false)
        view.stop()
    }
}
#endif

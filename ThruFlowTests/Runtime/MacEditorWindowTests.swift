#if os(macOS)
import Foundation
import Testing
@testable import ThruFlow

@MainActor
struct MacEditorWindowTests {
    @Test func sameSavedTaskReusesDraftUntilWindowCloses() {
        let windows = MacEditorWindows()
        let todo = Todo(title: "Window fixture", area: Area(name: "Fixture", type: .neutral))
        let request = MacEditorWindows.Request.task(.init(mode: .edit(todo)))
        let first = windows.register(request)
        #expect(windows.register(request) == first)
        #expect(windows.requests.count == 1)

        windows.remove(first)
        #expect(windows.requests[first] == nil)
        let reopened = windows.register(request)
        #expect(reopened != first)
        #expect(windows.requests.count == 1)
    }

    @Test func independentDraftsRetainTheirInitialContext() {
        let windows = MacEditorWindows()
        let startedAt = Date(timeIntervalSince1970: 1_700_000_000)
        let history = windows.register(.history(startedAt: startedAt, context: .flow))
        let task = windows.register(.task(.init(mode: .create, scheduledDate: startedAt)))
        let secondTask = windows.register(.task(.init(mode: .create, scheduledDate: startedAt)))
        #expect(task != secondTask)
        windows.remove(task)
        windows.remove(UUID()) // An unknown/restored request cannot disturb live drafts.
        #expect(windows.requests.count == 2)
        guard case .history(let retainedDate, let context) = windows.requests[history] else {
            Issue.record("History draft unexpectedly removed")
            return
        }
        #expect(retainedDate == startedAt)
        #expect(context == .flow)
    }

    @Test func flowHighlightsFollowOnlyTheirLiveWindow() {
        let windows = MacEditorWindows()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let first = windows.register(.history(startedAt: start, context: .flow))
        let second = windows.register(.history(startedAt: start.addingTimeInterval(3600), context: .flow))
        let task = windows.register(.history(startedAt: start, context: .task))
        #expect(windows.flowDraftIntervals[first]?.duration == TimeInterval(25 * 60))
        #expect(windows.flowDraftIntervals[task] == nil)
        windows.updateFlowDraft(first, startedAt: start, endedAt: start.addingTimeInterval(50 * 60))
        #expect(windows.flowDraftIntervals[first]?.duration == TimeInterval(50 * 60))
        windows.remove(first)
        windows.updateFlowDraft(first, startedAt: start, endedAt: start.addingTimeInterval(60))
        #expect(windows.flowDraftIntervals[first] == nil)
        #expect(windows.flowDraftIntervals[second]?.duration == TimeInterval(25 * 60))
        windows.updateFlowDraft(second, startedAt: start, endedAt: start)
        #expect(windows.flowDraftIntervals[second] == nil)
    }

    @Test func intervalsClipAcrossMidnightWithoutHighlightingTheirExclusiveEnd() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let midnight = Date(timeIntervalSince1970: 1_699_920_000)
        let firstDay = try #require(calendar.dateInterval(of: .day, for: midnight))
        let secondDay = DateInterval(start: firstDay.end, duration: 24 * 3600)
        let draft = MacHistoryRecordDraft(id: UUID(), interval: DateInterval(
            start: firstDay.end.addingTimeInterval(-15 * 60),
            end: firstDay.end.addingTimeInterval(15 * 60)
        ))
        #expect(draft.clipped(to: firstDay)?.duration == TimeInterval(15 * 60))
        #expect(draft.clipped(to: secondDay)?.duration == TimeInterval(15 * 60))
        let endsAtMidnight = MacHistoryRecordDraft(id: UUID(), interval: DateInterval(
            start: firstDay.end.addingTimeInterval(-25 * 60), end: firstDay.end
        ))
        #expect(endsAtMidnight.clipped(to: secondDay) == nil)
    }

}
#endif

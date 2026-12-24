import CoreGraphics
import Foundation
import Testing
@testable import ThruFlow

@MainActor
struct IOSPeriodSwipeTests {
    @Test func taskRefreshWaitsForTheLatestSwipeWithoutDelayingOrdinaryEdits() {
        let start = ContinuousClock.now
        let second = start.advanced(by: .milliseconds(100))
        let deadline = IOSPeriodSwipe.taskRefreshDeadline(now: second, swipeStarted: second)
        #expect(deadline > second.advanced(by: .milliseconds(IOSPeriodSwipe.durationMilliseconds)))
        #expect(deadline > IOSPeriodSwipe.taskRefreshDeadline(now: start, swipeStarted: start))
        let later = start.advanced(by: .seconds(1))
        #expect(IOSPeriodSwipe.taskRefreshDeadline(now: later, swipeStarted: start) == later.advanced(by: .milliseconds(180)))
        #expect(IOSPeriodSwipe.taskRefreshDeadline(now: start, swipeStarted: nil) == start.advanced(by: .milliseconds(180)))
    }

    @Test func adjacentDaysUseCalendarBoundariesAcrossDaylightSaving() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let sunday = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 8)))
        let monday = try #require(calendar.date(byAdding: .day, value: 1, to: sunday))
        let tuesday = try #require(calendar.date(byAdding: .day, value: 2, to: sunday))
        #expect(IOSPeriodSwipe.adjacentDays(sunday, monday, calendar: calendar))
        #expect(IOSPeriodSwipe.adjacentDays(monday, sunday, calendar: calendar))
        #expect(!IOSPeriodSwipe.adjacentDays(sunday, tuesday, calendar: calendar))
        #expect(!IOSPeriodSwipe.adjacentDays(sunday, sunday, calendar: calendar))
    }

    @Test func horizontalSwipesAdvanceExactlyOnePeriodInEitherDirection() {
        #expect(IOSPeriodSwipe.offset(
            translation: CGSize(width: -30, height: 4), predicted: CGSize(width: -175, height: 9)
        ) == 1)
        #expect(IOSPeriodSwipe.offset(
            translation: CGSize(width: 44, height: 0), predicted: CGSize(width: 44, height: 0)
        ) == -1)
    }

    @Test func tapsVerticalScrollAndReversalsDoNotTurnPages() {
        let flick = CGSize(width: 160, height: 10)
        #expect(IOSPeriodSwipe.offset(translation: .zero, predicted: flick) == nil)
        #expect(IOSPeriodSwipe.offset(translation: CGSize(width: 26, height: 34), predicted: flick) == nil)
        #expect(IOSPeriodSwipe.offset(translation: CGSize(width: -60, height: 5), predicted: flick) == nil)
        #expect(IOSPeriodSwipe.offset(translation: flick, predicted: CGSize(width: 80, height: 90)) == nil)
        #expect(IOSPeriodSwipe.offset(translation: flick, predicted: CGSize(width: 20, height: 0)) == nil)
    }
}

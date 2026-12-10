import CoreGraphics
import Foundation
import Testing
@testable import ThruFlow

@MainActor
struct IOSPeriodSwipeTests {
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

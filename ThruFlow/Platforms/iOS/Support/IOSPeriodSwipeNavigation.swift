import SwiftUI

enum IOSPeriodSwipe {
    static let durationMilliseconds = 240
    static let animation = Animation.easeOut(duration: Double(durationMilliseconds) / 1_000)

    static func taskRefreshDeadline(now: ContinuousClock.Instant, swipeStarted: ContinuousClock.Instant?) -> ContinuousClock.Instant {
        let normal = now.advanced(by: .milliseconds(180))
        guard let swipeStarted else { return normal }
        return max(normal, swipeStarted.advanced(by: .milliseconds(durationMilliseconds + 80)))
    }

    static func adjacentDays(_ first: Date, _ second: Date, calendar: Calendar) -> Bool {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: first),
                                           to: calendar.startOfDay(for: second)).day
        return days == 1 || days == -1
    }

    static func offset(translation: CGSize, predicted: CGSize) -> Int? {
        // A flick may finish quickly, but it must actually move horizontally.
        guard abs(translation.width) >= 24,
              abs(translation.width) > abs(translation.height) * 1.25,
              abs(predicted.width) >= 44,
              abs(predicted.width) > abs(predicted.height) * 1.25,
              translation.width.sign == predicted.width.sign else { return nil }
        return translation.width < 0 ? 1 : -1
    }
}

private struct IOSPeriodSwipeNavigationModifier<PageID: Hashable>: ViewModifier {
    let pageID: PageID
    let isEnabled: Bool
    let onNavigate: (Int) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var navigationDirection: Int?

    @ViewBuilder
    func body(content: Content) -> some View {
        if isEnabled {
            ZStack(alignment: .top) {
                content
                    .id(pageID)
                    .transition(.push(from: navigationDirection == 1 ? .trailing : .leading))
            }
            // Animate the replacement only, once the destination is ready. Date
            // queries, the strip and the contents of each row stay outside it.
            .animation(reduceMotion || navigationDirection == nil ? nil : IOSPeriodSwipe.animation, value: pageID)
            .onChange(of: pageID) { _, _ in navigationDirection = nil }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .mask {
                Rectangle().ignoresSafeArea(.container, edges: .bottom)
            }
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 24)
                    .onEnded { value in
                        guard let offset = IOSPeriodSwipe.offset(
                            translation: value.translation,
                            predicted: value.predictedEndTranslation
                        ) else { return }
                        navigationDirection = offset
                        onNavigate(offset)
                    }
            )
        } else {
            content
        }
    }
}

extension View {
    func iosPeriodSwipeNavigation<PageID: Hashable>(
        pageID: PageID,
        isEnabled: Bool = true,
        onNavigate: @escaping (Int) -> Void
    ) -> some View {
        modifier(
            IOSPeriodSwipeNavigationModifier(
                pageID: pageID,
                isEnabled: isEnabled,
                onNavigate: onNavigate
            )
        )
    }

    func iosHorizontalPeriodSwipe(
        isEnabled: Bool = true,
        onNavigate: @escaping (Int) -> Void
    ) -> some View {
        simultaneousGesture(
            DragGesture(minimumDistance: 24)
                .onEnded { value in
                    guard isEnabled else { return }
                    let horizontalDistance = value.predictedEndTranslation.width
                    let verticalDistance = value.predictedEndTranslation.height
                    guard abs(horizontalDistance) >= 44 else { return }
                    guard abs(horizontalDistance) > abs(verticalDistance) * 1.25 else { return }

                    withAnimation(.snappy(duration: 0.28)) {
                        onNavigate(horizontalDistance < 0 ? 1 : -1)
                    }
                }
        )
    }
}

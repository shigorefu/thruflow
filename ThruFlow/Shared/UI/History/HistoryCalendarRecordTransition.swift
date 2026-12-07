import SwiftUI

extension Animation {
    static var historyCalendarRecord: Animation { .easeInOut(duration: 1) }
}

extension AnyTransition {
    static var historyCalendarRecord: AnyTransition {
        .modifier(active: HistoryCalendarRecordReveal(fraction: 0),
                  identity: HistoryCalendarRecordReveal(fraction: 1))
    }
}

private struct HistoryCalendarRecordReveal: ViewModifier, Animatable {
    var fraction: CGFloat

    var animatableData: CGFloat {
        get { fraction }
        set { fraction = newValue }
    }

    func body(content: Content) -> some View {
        content.mask {
            Rectangle().scaleEffect(x: 1, y: fraction, anchor: .top)
        }
    }
}

extension View {
    /// Place the block in the grid's layout so its reveal mask uses its own bounds.
    func calendarBlockOrigin(x: CGFloat, y: CGFloat) -> some View {
        alignmentGuide(.leading) { _ in -x }
            .alignmentGuide(.top) { _ in -y }
    }
}

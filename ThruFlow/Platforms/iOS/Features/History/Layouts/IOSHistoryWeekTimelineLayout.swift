#if os(iOS)
import SwiftUI

/// Keeps seven minimum-width days scrollable on phones and fills wider viewports.
struct IOSHistoryWeekTimelineLayout<Content: View>: View {
    let dayCount: Int
    let timeGutter: CGFloat
    let contentHeight: CGFloat
    private let minimumColumnWidth: CGFloat = 132
    private let content: (CGFloat) -> Content

    init(
        dayCount: Int,
        timeGutter: CGFloat,
        contentHeight: CGFloat,
        @ViewBuilder content: @escaping (CGFloat) -> Content
    ) {
        self.dayCount = dayCount
        self.timeGutter = timeGutter
        self.contentHeight = contentHeight
        self.content = content
    }

    var body: some View {
        GeometryReader { geometry in
            let availableDaysWidth = max(geometry.size.width - timeGutter, 0)
            let columnWidth = max(minimumColumnWidth, availableDaysWidth / CGFloat(max(dayCount, 1)))

            ScrollView([.horizontal, .vertical]) {
                content(columnWidth)
                    .frame(
                        width: timeGutter + columnWidth * CGFloat(dayCount),
                        height: contentHeight
                    )
            }
            .defaultScrollAnchor(.topLeading)
        }
    }
}
#endif

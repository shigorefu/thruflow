#if os(iOS)
import SwiftUI

/// Uses the viewport and scaled minimum width without changing group identity.
struct IOSAreasBoardLayout<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var minimumGroupWidth = 240.0

    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        GeometryReader { geometry in
            let spacing: CGFloat = 14
            let availableWidth = max(0, geometry.size.width - 32)
            let fittedCount = Int((availableWidth + spacing) / (minimumGroupWidth + spacing))
            let columnCount = dynamicTypeSize.isAccessibilitySize ? 1 : min(3, max(1, fittedCount))
            ScrollView {
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: spacing, alignment: .top), count: columnCount),
                    alignment: .leading,
                    spacing: spacing
                ) {
                    content
                }
                .padding(16)
            }
        }
    }
}
#endif

#if os(iOS)
import SwiftUI

/// Owns dashboard arrangement while the feature supplies the same card hierarchy.
struct IOSFlowLayout<Content: View>: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        ScrollView {
            IOSFlowDashboardLayout(allowsColumns: horizontalSizeClass == .regular && !dynamicTypeSize.isAccessibilitySize) {
                content
            }
            .frame(maxWidth: 1_200)
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity)
        }
        .iosFlowScrollViewport()
    }
}
#endif

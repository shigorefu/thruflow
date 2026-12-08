#if os(iOS)
import SwiftUI

/// Expanded capture includes suggestions; compact capture floats them above input.
struct IOSTaskComposerLayout<Suggestions: View, Content: View>: View {
    let layout: IOSTasksLayout
    private let suggestions: () -> Suggestions
    private let content: Content

    init(
        layout: IOSTasksLayout,
        @ViewBuilder suggestions: @escaping () -> Suggestions,
        @ViewBuilder content: () -> Content
    ) {
        self.layout = layout
        self.suggestions = suggestions
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 8) {
            if layout == .expanded {
                suggestions()
            }

            content
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .overlay(alignment: .top) {
            if layout == .compact {
                VStack(spacing: 0) {
                    suggestions()
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .frame(height: 0, alignment: .bottom)
                .offset(y: -8)
            }
        }
    }
}
#endif

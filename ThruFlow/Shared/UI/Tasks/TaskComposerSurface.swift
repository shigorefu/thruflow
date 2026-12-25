#if os(iOS) || os(macOS)
import SwiftUI

/// Keep the field, tokens and actions on one surface as the draft grows.
struct TaskComposerSurface: ViewModifier {
    var insidePopover = false

    @ViewBuilder
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        if insidePopover {
            content
        } else {
            content.glassEffect(.regular, in: shape)
        }
    }
}
#endif

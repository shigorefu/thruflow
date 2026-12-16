#if os(iOS) || os(macOS)
import SwiftUI

/// Keep the field, tokens and actions on one surface as the draft grows.
struct TaskComposerSurface: ViewModifier {
    var insidePopover = false

    @ViewBuilder
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        if #available(iOS 26, macOS 26, *) {
            if insidePopover {
                content
            } else {
                content.glassEffect(.regular, in: shape)
            }
        } else {
            #if os(macOS)
            content
                .background(Color.primary.opacity(0.08), in: shape)
                .overlay { shape.strokeBorder(Color.primary.opacity(0.12)) }
            #else
            content
            #endif
        }
    }
}
#endif

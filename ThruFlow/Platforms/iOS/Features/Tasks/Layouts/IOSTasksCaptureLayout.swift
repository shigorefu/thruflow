#if os(iOS)
import SwiftUI

enum IOSTasksLayout {
    case compact
    case expanded

    init(horizontalSizeClass: UserInterfaceSizeClass?) {
        self = horizontalSizeClass == .regular ? .expanded : .compact
    }
}

/// Keeps capture at one structural position while compact width can hide it.
struct IOSTasksCaptureLayout<Composer: View>: ViewModifier {
    let hasMountedComposer: Bool
    let isComposerVisible: Bool
    let composerID: UUID
    let onAdd: () -> Void
    private let composer: () -> Composer

    init(
        hasMountedComposer: Bool,
        isComposerVisible: Bool,
        composerID: UUID,
        onAdd: @escaping () -> Void,
        @ViewBuilder composer: @escaping () -> Composer
    ) {
        self.hasMountedComposer = hasMountedComposer
        self.isComposerVisible = isComposerVisible
        self.composerID = composerID
        self.onAdd = onAdd
        self.composer = composer
    }

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if hasMountedComposer || isComposerVisible {
                    composer()
                        .id(composerID)
                        .frame(maxWidth: 640)
                        .frame(maxWidth: .infinity)
                        .background(.background)
                        .frame(height: isComposerVisible ? nil : 0)
                        .opacity(isComposerVisible ? 1 : 0)
                        .allowsHitTesting(isComposerVisible)
                        .accessibilityHidden(!isComposerVisible)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if !isComposerVisible {
                    Button(action: onAdd) {
                        Image(systemName: "plus")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 48, height: 48)
                            .background(Color.accentColor, in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 16)
                    .padding(.bottom, 14)
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
                    .accessibilityLabel(String(localized: "タスクを追加"))
                }
            }
    }
}
#endif

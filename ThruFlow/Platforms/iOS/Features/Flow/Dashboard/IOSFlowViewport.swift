#if os(iOS)
import SwiftUI

private enum IOSFlowViewportSpace {
    static let name = "flow.dashboard.viewport"
}

private struct IOSFlowViewportSizeKey: EnvironmentKey {
    static let defaultValue = CGSize.zero
}

private extension EnvironmentValues {
    var iosFlowViewportSize: CGSize {
        get { self[IOSFlowViewportSizeKey.self] }
        set { self[IOSFlowViewportSizeKey.self] = newValue }
    }
}

extension View {
    /// Install on the ScrollView so iOS 17 measures the actual scroll viewport.
    @ViewBuilder
    func iosFlowScrollViewport() -> some View {
        if #available(iOS 18, *) {
            self
        } else {
            modifier(IOSFlowScrollViewport())
        }
    }

    func onIOSFlowViewportChange(_ action: @escaping (Bool) -> Void) -> some View {
        modifier(IOSFlowViewportObserver(action: action))
    }
}

private struct IOSFlowScrollViewport: ViewModifier {
    @State private var size = CGSize.zero

    func body(content: Content) -> some View {
        content
            .coordinateSpace(.named(IOSFlowViewportSpace.name))
            .environment(\.iosFlowViewportSize, size)
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .task(id: proxy.size) {
                            guard !Task.isCancelled else { return }
                            size = proxy.size
                        }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
    }
}

private struct IOSFlowViewportObserver: ViewModifier {
    @Environment(\.iosFlowViewportSize) private var viewportSize
    let action: (Bool) -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content.onScrollVisibilityChange(threshold: 0.01, action)
        } else {
            content.background {
                GeometryReader { proxy in
                    let frame = proxy.frame(in: .named(IOSFlowViewportSpace.name))
                    let viewport = CGRect(origin: .zero, size: viewportSize)
                    let visible = visibility(of: frame, in: viewport)
                    Color.clear
                        .task(id: visible) {
                            guard !Task.isCancelled else { return }
                            action(visible)
                        }
                        .onDisappear { action(false) }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }

    private func visibility(of frame: CGRect, in viewport: CGRect) -> Bool {
        guard frame.width > 0, frame.height > 0, viewport.width > 0, viewport.height > 0 else { return false }
        let intersection = frame.intersection(viewport)
        guard !intersection.isNull else { return false }
        return intersection.width * intersection.height >= frame.width * frame.height * 0.01
    }
}
#endif

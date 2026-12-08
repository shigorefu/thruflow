#if os(iOS)
import SwiftUI
import UIKit

struct FlowRetainedRibbonHost: UIViewRepresentable {
    let input: FlowRetainedRibbonInput
    let label: String
    let value: String

    func makeUIView(context: Context) -> IOSFlowRetainedRibbonView {
        let view = IOSFlowRetainedRibbonView(frame: .zero)
        updateUIView(view, context: context)
        return view
    }

    func updateUIView(_ view: IOSFlowRetainedRibbonView, context: Context) {
        view.accessibilityLabel = label
        view.accessibilityValue = value
        view.update(input)
    }

    static func dismantleUIView(_ view: IOSFlowRetainedRibbonView, coordinator: ()) { view.stop() }
}

/// UIKit lifecycle adapter; all geometry, palette and animation live in the common renderer.
final class IOSFlowRetainedRibbonView: UIView {
    private lazy var renderer = FlowRetainedRibbonRenderer(root: layer)

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .image
        accessibilityIdentifier = "flow.stream"
        _ = renderer
    }
    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateLayout()
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { renderer.stop() }
        else {
            updateLayout()
            renderer.resume()
        }
    }
    private func updateLayout() {
        renderer.layout(bounds: bounds, scale: window?.screen.scale ?? traitCollection.displayScale)
    }
    func update(_ input: FlowRetainedRibbonInput) {
        updateLayout()
        renderer.update(input)
    }
    func stop() { renderer.stop() }
}
#endif

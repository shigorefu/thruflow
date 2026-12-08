#if os(macOS)
import AppKit
import SwiftUI

struct FlowRetainedRibbonHost: NSViewRepresentable {
    let input: FlowRetainedRibbonInput
    let label: String
    let value: String

    func makeNSView(context: Context) -> FlowRetainedRibbonView {
        let view = FlowRetainedRibbonView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: FlowRetainedRibbonView, context: Context) {
        view.updateAccessibility(label: label, value: value)
        view.update(input)
    }

    static func dismantleNSView(_ view: FlowRetainedRibbonView, coordinator: ()) { view.stop() }
}

/// AppKit lifecycle and accessibility adapter for the shared layer renderer.
final class FlowRetainedRibbonView: NSView {
    private lazy var renderer = FlowRetainedRibbonRenderer(root: layer!)
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityIdentifier("flow.stream")
        _ = renderer
    }
    required init?(coder: NSCoder) { nil }

    func updateAccessibility(label: String, value: String) {
        if accessibilityLabel() != label { setAccessibilityLabel(label) }
        guard accessibilityValueDescription() != value else { return }
        let hadValue = accessibilityValue() != nil
        setAccessibilityValue(value)
        setAccessibilityValueDescription(value)
        if hadValue && window != nil {
            NSAccessibility.post(element: self, notification: .valueChanged)
        }
    }

    override func layout() {
        super.layout()
        updateLayout()
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateLayout()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { renderer.stop() }
        else { renderer.resume() }
    }
    private func updateLayout() {
        renderer.layout(bounds: bounds, scale: window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2)
    }
    func update(_ input: FlowRetainedRibbonInput) {
        updateLayout()
        renderer.update(input)
    }
    func stop() { renderer.stop() }
}
#endif

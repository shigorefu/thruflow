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

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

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
        let center = NotificationCenter.default
        center.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        if let window {
            center.addObserver(self, selector: #selector(occlusionChanged(_:)),
                               name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }
        visibilityChanged()
    }
    @objc private func occlusionChanged(_ notification: Notification) {
        visibilityChanged()
    }
    override func viewDidHide() {
        super.viewDidHide()
        renderer.stop()
    }
    override func viewDidUnhide() {
        super.viewDidUnhide()
        visibilityChanged()
    }
    private func visibilityChanged() {
        if let window, window.isVisible, !window.isMiniaturized,
           window.occlusionState.contains(.visible), !NSApp.isHidden, !isHiddenOrHasHiddenAncestor {
            renderer.resume()
        } else {
            renderer.stop()
        }
    }
    private func updateLayout() {
        renderer.layout(bounds: bounds, scale: window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2)
    }
    func update(_ input: FlowRetainedRibbonInput) {
        updateLayout()
        renderer.update(input)
    }
    func stop() {
        NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        renderer.stop()
    }
}
#endif

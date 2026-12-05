#if os(macOS)
import AppKit
import QuartzCore
import SwiftUI

struct TimelineLayerSegment: Equatable {
    var x: CGFloat
    var width: CGFloat
    var color: NSColor
}

struct TimelineLayerBar: Equatable {
    var id: String
    var x: CGFloat
    var width: CGFloat
    var recordedWidth: CGFloat
    var color: NSColor
    var shadowOpacity: Float
    var plannedOpacity: Float = 1
    var segments: [TimelineLayerSegment]
}

/// AppKit owns only the decorative layer tree. SwiftUI keeps all interaction,
/// immutable day inputs, and the visibility-scoped semantic date schedule.
struct TimelineBarsNativeSurface: NSViewRepresentable {
    let bars: [TimelineLayerBar]
    let reduceMotion: Bool
    let isDark: Bool

    func makeNSView(context: Context) -> TimelineBarsNativeView {
        TimelineBarsNativeView(frame: .zero)
    }

    func updateNSView(_ view: TimelineBarsNativeView, context: Context) {
        view.update(bars: bars, reduceMotion: reduceMotion, isDark: isDark)
    }

    static func dismantleNSView(_ view: TimelineBarsNativeView, coordinator: ()) {
        view.stop()
    }
}

@MainActor
final class TimelineBarsNativeView: NSView {
    private final class BarLayers {
        let root = CALayer()
        let planned = CALayer()
        let recorded = CALayer()
        var fills: [CALayer] = []
        var target: TimelineLayerBar?
        var removal: Task<Void, Never>?

        init() {
            root.anchorPoint = .zero
            root.bounds = CGRect(x: 0, y: 0, width: 0, height: 18)
            for capsule in [planned, recorded] {
                capsule.anchorPoint = .zero
                capsule.bounds = CGRect(x: 0, y: 0, width: 0, height: 18)
                capsule.cornerRadius = 9
                capsule.cornerCurve = .circular
                capsule.masksToBounds = true
                root.addSublayer(capsule)
            }
        }
    }

    private var nodes: [String: BarLayers] = [:]
    private var hasInput = false
    private var previousReduceMotion = false
    private var previousDark: Bool?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        setScale()
    }

    private func setScale() {
        let scale = window?.backingScaleFactor ?? 1
        for node in nodes.values {
            for item in [node.root, node.planned, node.recorded] + node.fills {
                item.contentsScale = scale
            }
        }
    }

    func update(bars: [TimelineLayerBar], reduceMotion: Bool, isDark: Bool) {
        let animate = hasInput && !reduceMotion
        let appearanceChanged = previousDark != isDark
        let motionChanged = previousReduceMotion != reduceMotion
        previousDark = isDark
        previousReduceMotion = reduceMotion
        hasInput = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let ids = Set(bars.map(\.id))
        for (index, bar) in bars.enumerated() {
            let node = nodes[bar.id] ?? BarLayers()
            let inserted = nodes[bar.id] == nil
            if inserted {
                nodes[bar.id] = node
                layer?.addSublayer(node.root)
                node.root.position = CGPoint(x: bar.x, y: 0)
            }
            node.root.zPosition = CGFloat(index)
            node.removal?.cancel()
            node.removal = nil
            guard node.target != bar || appearanceChanged || motionChanged else { continue }
            node.target = bar
            set(node.root, key: "position", value: NSValue(point: CGPoint(x: bar.x, y: 0)), animate: animate)
            setWidth(node.root, width: bar.width, animate: animate)
            setWidth(node.planned, width: bar.width, animate: animate)
            setWidth(node.recorded, width: bar.recordedWidth, animate: animate)
            set(node.planned, key: "opacity", value: NSNumber(value: bar.plannedOpacity), animate: animate)
            effectiveAppearance.performAsCurrentDrawingAppearance {
                node.planned.backgroundColor = bar.color.cgColor
                node.root.shadowColor = (bar.segments.first?.color ?? bar.color).cgColor
                node.root.shadowOpacity = bar.shadowOpacity
                node.root.shadowRadius = 5
                node.root.shadowOffset = .zero
                let existingFillCount = node.fills.count
                while node.fills.count < bar.segments.count {
                    let fill = CALayer()
                    fill.anchorPoint = .zero
                    fill.bounds = CGRect(x: 0, y: 0, width: 0, height: 18)
                    node.recorded.addSublayer(fill)
                    node.fills.append(fill)
                }
                while node.fills.count > bar.segments.count { node.fills.removeLast().removeFromSuperlayer() }
                for (index, pair) in zip(node.fills, bar.segments).enumerated() {
                    let (fill, segment) = pair
                    let animateFill = animate && !inserted && index < existingFillCount
                    set(fill, key: "position", value: NSValue(point: CGPoint(x: segment.x, y: 0)), animate: animateFill)
                    setWidth(fill, width: segment.width, animate: animateFill)
                    fill.backgroundColor = segment.color.cgColor
                }
            }
        }
        for (id, node) in nodes where !ids.contains(id) && node.target != nil {
            node.target = nil
            for item in [node.root, node.planned, node.recorded] { setWidth(item, width: 0, animate: animate) }
            node.removal?.cancel()
            if animate {
                node.removal = Task { @MainActor [weak self, weak node] in
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                    guard let self, let node, node.target == nil else { return }
                    node.root.removeFromSuperlayer()
                    self.nodes.removeValue(forKey: id)
                }
            } else {
                node.root.removeFromSuperlayer()
                nodes.removeValue(forKey: id)
            }
        }
        if reduceMotion && motionChanged {
            for (id, node) in nodes where node.target == nil {
                node.removal?.cancel()
                node.root.removeFromSuperlayer()
                nodes.removeValue(forKey: id)
            }
        }
        setScale()
    }

    private func setWidth(_ layer: CALayer, width: CGFloat, animate: Bool) {
        set(layer, key: "bounds", value: NSValue(rect: CGRect(x: 0, y: 0, width: max(0, width), height: 18)), animate: animate)
    }

    private func set(_ layer: CALayer, key: String, value: NSValue, animate: Bool) {
        let old = layer.presentation()?.value(forKeyPath: key) ?? layer.value(forKeyPath: key)
        let changed = (layer.value(forKeyPath: key) as? NSValue) != value
        guard changed || !animate else { return }
        layer.removeAnimation(forKey: key)
        layer.setValue(value, forKeyPath: key)
        if animate {
            let animation = CABasicAnimation(keyPath: key)
            animation.fromValue = old
            animation.toValue = value
            animation.duration = 1
            animation.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil)
            animation.fillMode = .backwards
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(animation, forKey: key)
        }
    }

    func stop() {
        for node in nodes.values {
            node.removal?.cancel()
            node.root.removeFromSuperlayer()
        }
        nodes.removeAll()
    }
}

#endif

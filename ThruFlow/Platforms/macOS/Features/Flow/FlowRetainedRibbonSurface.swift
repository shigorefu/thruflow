#if os(macOS)
import AppKit
import QuartzCore
import SwiftUI

/// Native retained animation. SwiftUI supplies semantic changes only; Core
/// Animation owns the smooth ribbon motion and has no app display callback.
struct FlowRetainedRibbonSurface: View, Equatable {
    let blocks: Double
    let flowCount: Int
    let palette: [String]
    let paletteWeights: [Double]
    let dailySeed: UInt64
    let isActive: Bool
    let mode: FlowMode
    let breakStyle: FlowStreamBreakStyle
    let breakInteraction: FlowBreakInteraction?
    let isRenderingEnabled: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    init(blocks: Double, flowCount: Int, palette: [String], paletteWeights: [Double], dailySeed: UInt64,
         isActive: Bool, mode: FlowMode, breakStyle: FlowStreamBreakStyle,
         breakInteraction: FlowBreakInteraction?, isRenderingEnabled: Bool) {
        self.blocks = blocks; self.flowCount = flowCount; self.palette = palette
        self.paletteWeights = paletteWeights; self.dailySeed = dailySeed; self.isActive = isActive
        self.mode = mode; self.breakStyle = breakStyle; self.breakInteraction = breakInteraction
        self.isRenderingEnabled = isRenderingEnabled
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.blocks == rhs.blocks && lhs.flowCount == rhs.flowCount &&
        lhs.palette == rhs.palette && lhs.paletteWeights == rhs.paletteWeights &&
        lhs.dailySeed == rhs.dailySeed && lhs.isActive == rhs.isActive &&
        lhs.mode == rhs.mode && lhs.breakStyle == rhs.breakStyle &&
        lhs.breakInteraction == rhs.breakInteraction && lhs.isRenderingEnabled == rhs.isRenderingEnabled
    }

    var body: some View {
        let state = FlowVisualState(blocks: blocks, flowCount: flowCount, isActive: isActive, mode: mode)
        FlowRetainedRibbonHost(input: FlowRetainedRibbonInput(
            state: state, seed: dailySeed,
            colors: FlowStreamPaletteLayout.ribbonColorHexes(palette: palette, weights: paletteWeights, ribbonCount: 7),
            dark: colorScheme == .dark, active: isActive, breakStyle: breakStyle,
            interaction: breakInteraction, halfBlocks: Int(floor(max(0, blocks) * 2)),
            paused: reduceMotion || scenePhase != .active || !isRenderingEnabled || ProcessInfo.processInfo.arguments.contains("--uitesting"),
            lowPower: lowPower
        ))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "今日のFlow"))
        .accessibilityValue(accessibilityValue(state))
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }

    private func accessibilityValue(_ state: FlowVisualState) -> String {
        switch breakStyle {
        case .regular: return String(localized: "休憩")
        case .long: return String(localized: "長休憩")
        case .none: break
        }
        switch state.progress {
        case ..<0.01: return String(localized: "まだFlowはありません")
        case ..<0.34: return String(localized: "小さなフロー")
        case ..<0.84: return String(localized: "育っているフロー")
        default: return String(localized: "満ちているフロー")
        }
    }
}

struct FlowRetainedRibbonInput: Equatable {
    let state: FlowVisualState
    let seed: UInt64
    let colors: [String]
    let dark: Bool
    let active: Bool
    let breakStyle: FlowStreamBreakStyle
    let interaction: FlowBreakInteraction?
    let halfBlocks: Int
    let paused: Bool
    let lowPower: Bool
    var rate: Float { active && !lowPower ? 60 : 30 }
}

private struct FlowRetainedRibbonHost: NSViewRepresentable {
    let input: FlowRetainedRibbonInput
    func makeNSView(context: Context) -> FlowRetainedRibbonView {
        let view = FlowRetainedRibbonView()
        view.update(input)
        return view
    }
    func updateNSView(_ view: FlowRetainedRibbonView, context: Context) { view.update(input) }
    static func dismantleNSView(_ view: FlowRetainedRibbonView, coordinator: ()) { view.stop() }
}

final class FlowRetainedRibbonView: NSView {
    private let motion = CALayer()
    private var ribbons: [CAGradientLayer] = []
    private var masks: [[CAShapeLayer]] = []
    private var input: FlowRetainedRibbonInput?
    private var lastSize = CGSize.zero
    private var frozen = false
    private var impulseAt: Date?

    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.addSublayer(motion)
        setAccessibilityElement(false)
        for _ in 0..<7 {
            let ribbon = CAGradientLayer()
            let mask = CALayer()
            let strokes = Self.softMaskStrokes()
            strokes.forEach { mask.addSublayer($0) }
            ribbon.mask = mask
            ribbon.startPoint = CGPoint(x: 0, y: 0.5)
            ribbon.endPoint = CGPoint(x: 1, y: 0.5)
            ribbon.locations = [0, 0.18, 0.5, 0.82, 1]
            ribbon.shouldRasterize = true
            motion.addSublayer(ribbon)
            ribbons.append(ribbon)
            masks.append(strokes)
        }
    }
    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        guard bounds.size != lastSize else { return }
        lastSize = bounds.size
        renderGeometry(animated: false)
        installMotionIfNeeded(refreshRate: true)
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        renderGeometry(animated: false)
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stop() }
        else if let current = input {
            input = nil
            update(current)
        }
    }

    func update(_ next: FlowRetainedRibbonInput) {
        let previous = input
        guard previous != next else { return }
        input = next
        let geometryChanged = previous?.seed != next.seed || previous?.state != next.state || previous?.colors != next.colors || previous?.dark != next.dark || previous?.breakStyle != next.breakStyle
        if geometryChanged { renderGeometry(animated: previous != nil && !next.paused) }
        if previous?.rate != next.rate { installMotionIfNeeded(refreshRate: true) }
        else { installMotionIfNeeded(refreshRate: false) }
        let visible = window?.isVisible != false && window?.isMiniaturized != true && (window?.occlusionState.contains(.visible) ?? true)
        let pause = next.paused || !visible
        let now = CACurrentMediaTime()
        setSpeed(pause ? 0 : 1, on: motion, at: now)
        frozen = pause
        if pause { removeFiniteTransitions() }
        let desired: Float = next.breakStyle == .long ? 0.30 : next.breakStyle == .regular ? 0.44 : next.active ? Float(0.95 + next.state.progress * 0.8) : Float(0.28 + next.state.progress * 0.22)
        for ribbon in ribbons { setSpeed(desired, on: ribbon, at: now) }
        if let previous, next.halfBlocks > previous.halfBlocks { impulseAt = .now }
        syncTransient(now: .now)
    }

    private func setSpeed(_ speed: Float, on target: CALayer, at now: CFTimeInterval) {
        guard target.speed != speed else { return }
        let local = target.convertTime(now, from: nil)
        let parent = target.superlayer?.convertTime(now, from: nil) ?? now
        target.speed = speed
        target.timeOffset = local
        target.beginTime = parent
    }

    func stop() {
        setSpeed(0, on: motion, at: CACurrentMediaTime())
        frozen = true
        motion.removeAnimation(forKey: "reaction")
        removeFiniteTransitions()
    }

    private func removeFiniteTransitions() {
        layer?.removeAnimation(forKey: "backgroundColor")
        for ribbon in ribbons { ribbon.removeAnimation(forKey: "palette") }
        for mask in masks.flatMap({ $0 }) {
            mask.removeAnimation(forKey: "geometry")
            mask.removeAnimation(forKey: "thickness")
        }
    }

    private func renderGeometry(animated: Bool) {
        guard let input, bounds.width > 0, bounds.height > 0 else { return }
        let size = bounds.size
        let appearance = DailyFlowAppearance(seed: input.seed)
        let reveal = input.state.identityReveal
        let background = input.dark ? NSColor(red: 0.025 - 0.003 * reveal, green: 0.032 - 0.003 * reveal, blue: 0.052 - 0.004 * reveal, alpha: 1) : NSColor(red: 0.91 + 0.015 * reveal, green: 0.93 + 0.01 * reveal, blue: 0.96 + 0.005 * reveal, alpha: 1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let previousBackground = layer?.presentation()?.backgroundColor ?? layer?.backgroundColor
        layer?.backgroundColor = background.cgColor
        if animated, let previousBackground {
            let transition = CABasicAnimation(keyPath: "backgroundColor")
            transition.fromValue = previousBackground; transition.toValue = background.cgColor
            transition.duration = 0.8
            transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer?.add(transition, forKey: "backgroundColor")
        }
        motion.frame = bounds
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        for index in 0..<7 {
            let ribbon = ribbons[index]
            let strokes = masks[index]
            let box = CGRect(x: -size.width * 0.20, y: -size.height * 0.28, width: size.width * 1.40, height: size.height * 1.56)
            ribbon.frame = box
            ribbon.rasterizationScale = scale
            ribbon.contentsScale = scale
            ribbon.mask?.frame = ribbon.bounds
            let path = ribbonPath(index: index, size: box.size, state: input.state, appearance: appearance)
            let growth = input.state.progress * input.state.progress * (3 - 2 * input.state.progress)
            let width = box.height * (0.035 + 0.11 * growth)
            ribbon.opacity = index == 6 ? Float(reveal) : 1
            for (level, stroke) in strokes.enumerated() {
                let previousPath = stroke.presentation()?.path ?? stroke.path
                let previousWidth = stroke.presentation()?.lineWidth ?? stroke.lineWidth
                stroke.frame = ribbon.bounds
                stroke.contentsScale = scale
                stroke.path = path
                stroke.lineWidth = width * (1 - Double(level) / Double(strokes.count - 1) * 0.92)
                if animated, let previousPath {
                    let transition = CABasicAnimation(keyPath: "path")
                    transition.fromValue = previousPath; transition.toValue = path
                    transition.duration = 0.8
                    transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    transition.preferredFrameRateRange = CAFrameRateRange(minimum: input.rate, maximum: input.rate, preferred: input.rate)
                    stroke.add(transition, forKey: "geometry")
                    let thickness = CABasicAnimation(keyPath: "lineWidth")
                    thickness.fromValue = previousWidth; thickness.toValue = stroke.lineWidth
                    thickness.duration = transition.duration
                    thickness.timingFunction = transition.timingFunction
                    thickness.preferredFrameRateRange = transition.preferredFrameRateRange
                    stroke.add(thickness, forKey: "thickness")
                }
            }
            let source = NSColor(Color(hex: input.colors[index])).usingColorSpace(.sRGB) ?? .systemBlue
            let hue = source.blended(withFraction: input.dark ? 0.20 : 0.14, of: input.dark ? .white : background) ?? source
            let strength = input.dark ? 0.16 + 0.50 * reveal : 0.10 + 0.38 * reveal
            let previousColors = ribbon.presentation()?.colors ?? ribbon.colors
            ribbon.colors = [hue.withAlphaComponent(0).cgColor, hue.withAlphaComponent(strength * 0.45).cgColor, hue.withAlphaComponent(strength).cgColor, hue.withAlphaComponent(strength * 0.68).cgColor, hue.withAlphaComponent(0).cgColor]
            if animated, let previousColors {
                let transition = CABasicAnimation(keyPath: "colors")
                transition.fromValue = previousColors; transition.toValue = ribbon.colors
                transition.duration = 0.8
                transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                transition.preferredFrameRateRange = CAFrameRateRange(minimum: input.rate, maximum: input.rate, preferred: input.rate)
                ribbon.add(transition, forKey: "palette")
            }
        }
        CATransaction.commit()
    }

    private func ribbonPath(index: Int, size: CGSize, state: FlowVisualState, appearance: DailyFlowAppearance) -> CGPath {
        let width = size.width, height = size.height
        let ordinal = Double(index) / 6
        let growth = state.progress * state.progress * (3 - 2 * state.progress)
        // At full growth the band centers span about 60% of the visible
        // canvas, with soft shoulders extending the stream to roughly 80%.
        let spread = 0.035 + 0.345 * growth
        let center = height * (0.5 + (ordinal - 0.5) * spread + (appearance.topology - 0.5) * 0.04 * state.identityReveal)
        let bend = height * (0.07 + 0.10 * growth + appearance.bend * 0.035) * state.waveFrequency
        let phase = (ordinal - 0.5) * height * state.turbulence * (0.025 + 0.055 * growth)
        let p = CGMutablePath()
        p.move(to: CGPoint(x: -width * 0.05, y: center + phase))
        p.addCurve(to: CGPoint(x: width * 1.05, y: center - phase), control1: CGPoint(x: width * 0.30, y: center - bend), control2: CGPoint(x: width * 0.68, y: center + bend))
        return p
    }

    /// Nine retained strokes approximate a Gaussian alpha shoulder. They are
    /// rasterized with each gradient only when inputs or geometry change.
    private static func softMaskStrokes() -> [CAShapeLayer] {
        var accumulated = 0.0
        return (0..<9).map { level in
            let distance = 1 - Double(level) / 8
            let target = exp(-distance * distance * 4.5) * 0.85
            let alpha = (target - accumulated) / (1 - accumulated)
            accumulated = target
            let stroke = CAShapeLayer()
            stroke.fillColor = nil
            stroke.strokeColor = NSColor.white.withAlphaComponent(alpha).cgColor
            stroke.lineCap = .round
            stroke.lineJoin = .round
            return stroke
        }
    }

    private func installMotionIfNeeded(refreshRate: Bool) {
        guard let input else { return }
        for (index, ribbon) in ribbons.enumerated() {
            guard refreshRate || ribbon.animation(forKey: "current") == nil else { continue }
            let previous = ribbon.animation(forKey: "current")
            let x = CAKeyframeAnimation(keyPath: "transform.translation.x")
            x.values = [0, bounds.width * 0.025, 0, -bounds.width * 0.025, 0]
            let y = CAKeyframeAnimation(keyPath: "transform.translation.y")
            let amplitude = max(2, bounds.height * (0.022 + Double(index) * 0.004))
            y.values = [0, amplitude, 0, -amplitude, 0]
            let rotation = CAKeyframeAnimation(keyPath: "transform.rotation.z")
            rotation.values = [0, 0.018, 0, -0.018, 0]
            let breathing = CAKeyframeAnimation(keyPath: "transform.scale.y")
            breathing.values = [1, 1.075, 1, 0.94, 1]
            let group = CAAnimationGroup()
            group.animations = [x, y, rotation, breathing]
            group.duration = 10 + Double(index) * 1.35
            for animation in [x, y, rotation, breathing] {
                animation.duration = group.duration
                animation.calculationMode = .cubic
            }
            group.repeatCount = .infinity
            group.beginTime = previous?.beginTime ?? ribbon.convertTime(CACurrentMediaTime(), from: nil)
            group.timeOffset = previous?.timeOffset ?? Double(index) * 1.7
            group.preferredFrameRateRange = CAFrameRateRange(minimum: input.rate, maximum: input.rate, preferred: input.rate)
            // Replacing only the cadence preserves the ribbon's local phase.
            ribbon.add(group, forKey: "current")
        }
    }

    private func isApplicable(_ interaction: FlowBreakInteraction, style: FlowStreamBreakStyle) -> Bool {
        switch interaction.kind {
        case .requested: return true
        case .started(isLong: false): return style == .regular
        case .started(isLong: true): return style == .long
        }
    }

    private func syncTransient(now: Date) {
        guard let input else { return }
        let interaction = input.interaction
        var start = impulseAt
        var duration = 1.8
        var strength = 0.045
        if let interaction, isApplicable(interaction, style: input.breakStyle) {
            let candidate = FlowStreamReactionTiming.duration(for: interaction.kind)
            if now.timeIntervalSince(interaction.occurredAt) <= candidate {
                start = interaction.occurredAt
                duration = candidate
                switch interaction.kind {
                case .requested: strength = 0.07
                case .started(isLong: false): strength = 0.11
                case .started(isLong: true): strength = 0.18
                }
            }
        }
        motion.removeAnimation(forKey: "reaction")
        guard !frozen, let start, now.timeIntervalSince(start) >= 0, now.timeIntervalSince(start) < duration else { return }
        let pulse = CAKeyframeAnimation(keyPath: "transform.scale.y")
        pulse.values = [1, 1 + strength, 1]
        pulse.keyTimes = [0, 0.5, 1]
        pulse.duration = duration
        pulse.timeOffset = now.timeIntervalSince(start)
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        pulse.preferredFrameRateRange = CAFrameRateRange(minimum: input.rate, maximum: input.rate, preferred: input.rate)
        motion.add(pulse, forKey: "reaction")
    }
}

#endif

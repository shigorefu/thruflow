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
    @Environment(\.locale) private var locale
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var paletteTransition = FlowPaletteTransition()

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
        let paused = reduceMotion || !isRenderingEnabled || ProcessInfo.processInfo.arguments.contains("--uitesting")
        let request = PaletteRequest(
            colors: FlowStreamPaletteLayout.ribbonColorHexes(
                palette: palette, weights: paletteWeights, ribbonCount: FlowVisualState.ribbonCount
            ),
            animated: !paused
        )
        FlowRetainedRibbonHost(input: FlowRetainedRibbonInput(
            state: state, seed: dailySeed,
            colors: !paused && !paletteTransition.target.isEmpty ? paletteTransition.target : request.colors,
            dark: colorScheme == .dark, active: isActive, breakStyle: breakStyle,
            interaction: breakInteraction, halfBlocks: Int(floor(max(0, blocks) * 2)),
            paused: paused,
            lowPower: lowPower
        ), label: String(localized: "今日のFlow", locale: locale),
           value: Self.accessibilityValue(progress: state.progress, flowCount: flowCount,
                                         breakStyle: breakStyle, locale: locale))
        .task(id: request) {
            paletteTransition.receive(request.colors, at: .now, animated: request.animated)
            while let start = paletteTransition.startedAt {
                let remaining = FlowPaletteTransition.duration - Date.now.timeIntervalSince(start)
                do { try await Task.sleep(for: .seconds(max(0, remaining))) }
                catch { return }
                guard !Task.isCancelled else { return }
                paletteTransition.advance(at: .now)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }

    private struct PaletteRequest: Equatable {
        let colors: [String]
        let animated: Bool
    }

    static func accessibilityValue(progress: Double, flowCount: Int, breakStyle: FlowStreamBreakStyle,
                                   locale: Locale = .current) -> String {
        switch breakStyle {
        case .regular: return String(localized: "休憩", locale: locale)
        case .long: return String(localized: "長休憩", locale: locale)
        case .none: break
        }
        switch progress {
        case ..<0.01 where flowCount == 0: return String(localized: "まだFlowはありません", locale: locale)
        case ..<0.34: return String(localized: "小さなフロー", locale: locale)
        case ..<0.84: return String(localized: "育っているフロー", locale: locale)
        default: return String(localized: "満ちているフロー", locale: locale)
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
    var driftSpeed: Float {
        switch breakStyle {
        case .long: 0.30
        case .regular: 0.44
        case .none: active ? Float(state.speed) : Float(0.28 + state.progress * 0.22)
        }
    }
}

private struct FlowRetainedRibbonHost: NSViewRepresentable {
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

final class FlowRetainedRibbonView: NSView {
    private let motion = CALayer()
    private let colorClock = FlowAnimationClock()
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
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityIdentifier("flow.stream")
        for _ in 0..<7 {
            let ribbon = CAGradientLayer()
            let mask = CALayer()
            let strokes = Self.softMaskStrokes()
            strokes.forEach { mask.addSublayer($0) }
            mask.shouldRasterize = true
            ribbon.mask = mask
            ribbon.startPoint = CGPoint(x: 0, y: 0.5)
            ribbon.endPoint = CGPoint(x: 1, y: 0.5)
            ribbon.locations = FlowRibbonPalette.positions.map { NSNumber(value: Double($0)) }
            ribbon.shouldRasterize = true
            motion.addSublayer(ribbon)
            ribbons.append(ribbon)
            masks.append(strokes)
        }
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
        let time = motion.convertTime(CACurrentMediaTime(), from: nil)
        _ = colorClock.phase(at: time, speed: previous?.state.speed ?? next.state.speed, isPaused: false)
        input = next
        let reshapes = previous?.seed != next.seed || previous?.state != next.state || previous?.breakStyle != next.breakStyle
        if previous?.rate != next.rate { installMotionIfNeeded(refreshRate: true) }
        else { installMotionIfNeeded(refreshRate: false) }
        // The dashboard observes the host window and viewport continuously.
        let pause = next.paused
        let now = CACurrentMediaTime()
        setSpeed(pause ? 0 : 1, on: motion, at: now)
        frozen = pause
        if pause { removeFiniteTransitions() }
        if reshapes || previous?.colors != next.colors || previous?.dark != next.dark {
            renderGeometry(animated: previous != nil && !pause, reshapes: reshapes,
                           sweepsPalette: previous?.colors != next.colors)
        }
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

    private func renderGeometry(animated: Bool, reshapes: Bool = true, sweepsPalette: Bool = false) {
        guard let input, bounds.width > 0, bounds.height > 0 else { return }
        let size = bounds.size
        let appearance = DailyFlowAppearance(seed: input.seed)
        let palette = FlowRibbonPalette(hexes: input.colors, appearance: appearance)
        let time = motion.convertTime(CACurrentMediaTime(), from: nil)
        let phase = colorClock.phase(at: time, speed: input.state.speed, isPaused: false)
        let reveal = input.state.identityReveal
        let background = input.dark ? NSColor(red: 0.030 - 0.004 * reveal, green: 0.043 - 0.005 * reveal, blue: 0.078 - 0.008 * reveal, alpha: 1) : NSColor(red: 0.91 + 0.015 * reveal, green: 0.93 + 0.01 * reveal, blue: 0.96 + 0.005 * reveal, alpha: 1)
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
            let box = CGRect(x: -size.width * 0.20, y: -size.height * 0.28, width: size.width * 1.40, height: size.height * 1.56)
            let colors = palette.stops(for: index, state: input.state, dark: input.dark, background: background)
            let changed = (ribbon.colors as? [CGColor]) != colors
            let ongoing = ribbon.animation(forKey: "palette") as? CAKeyframeAnimation
            let previousColors = (ribbon.presentation()?.colors ?? ribbon.colors) as? [CGColor]
            let cycle = ribbon.animation(forKey: "colorCycle") as? CAKeyframeAnimation
            let visibleLane = index < 6 || input.state.identityReveal > 0
            let varies = visibleLane && palette.variesWithPhase(in: index, state: input.state)
            // A single-colour lane can cache the entire ribbon. For changing
            // gradients only the soft mask is cached and reused by the compositor.
            ribbon.shouldRasterize = !varies
            let speed = Float(input.state.speed)
            let now = ribbon.convertTime(CACurrentMediaTime(), from: nil)
            let speedChanged = cycle.map { $0.speed != speed } ?? false
            if varies, changed || cycle == nil || speedChanged {
                let previousCycle = changed ? nil : (cycle?.copy() as? CAKeyframeAnimation)
                let animation = previousCycle ?? palette.colorCycle(for: index, state: input.state, dark: input.dark, background: background)
                animation.speed = speed
                animation.beginTime = now
                animation.timeOffset = phase.truncatingRemainder(dividingBy: animation.duration)
                ribbon.add(animation, forKey: "colorCycle")
            } else if !varies, cycle != nil {
                ribbon.removeAnimation(forKey: "colorCycle")
            }
            if changed || (varies && speedChanged && ongoing != nil) {
                ribbon.colors = colors
                let startColors = sweepsPalette ? previousColors : ongoing?.values?.first as? [CGColor]
                if animated, let startColors, startColors.count == colors.count {
                    let remaining = sweepsPalette ? FlowPaletteTransition.duration
                        : max(0, FlowPaletteTransition.duration - (now - (ongoing?.beginTime ?? now)))
                    let target = varies ? palette.stops(for: index, state: input.state, dark: input.dark,
                                                        background: background, phase: phase + remaining * input.state.speed) : colors
                    let transition = FlowRibbonPalette.sweep(from: startColors, to: target)
                    transition.beginTime = sweepsPalette ? now : ongoing?.beginTime ?? now
                    transition.preferredFrameRateRange = CAFrameRateRange(minimum: input.rate, maximum: input.rate, preferred: input.rate)
                    ribbon.add(transition, forKey: "palette")
                } else {
                    ribbon.removeAnimation(forKey: "palette")
                }
            }
            guard reshapes else { continue }
            let strokes = masks[index]
            ribbon.frame = box
            ribbon.rasterizationScale = scale
            ribbon.contentsScale = scale
            ribbon.mask?.frame = ribbon.bounds
            ribbon.mask?.rasterizationScale = scale
            let path = ribbonPath(index: index, canvas: size, box: box, state: input.state, appearance: appearance)
            let depth = index % 3
            let legacyScale = [1.30, 0.92, 0.58][depth]
            let dailyScale = [1.20, 0.98, 0.78][depth]
            let legacyWidth = (0.070 + 0.035 * input.state.volume) * legacyScale
            let dailyWidth = (0.044 + 0.022 * input.state.volume) * dailyScale
            let width = size.height * 4 * (legacyWidth + (dailyWidth - legacyWidth) * reveal)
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
        }
        CATransaction.commit()
    }

    private func ribbonPath(index: Int, canvas: CGSize, box: CGRect, state: FlowVisualState, appearance: DailyFlowAppearance) -> CGPath {
        let lane = Double(min(index, 5)) / 5
        let dailyLane = Double(index) / 6
        let depth = Double(index % 3) - 1
        let phase = Double(index) * 0.91
        let topology = appearance.topology * 2 * Double.pi
        let reveal = state.identityReveal
        func center(_ x: Double) -> Double {
            let spine = 0.5 + sin(x * .pi * 1.45) * 0.070 + sin(x * .pi * 1.44) * 0.028
            let stagger = sin(x * .pi * 2 * state.waveFrequency + phase) * (0.035 + 0.040 * state.turbulence)
                + sin(x * .pi * 4 * (0.72 + Double(index) * 0.041) - phase * 0.63) * 0.020 * state.turbulence * state.detail
            let legacy = spine + (lane - 0.5) * 0.49 + depth * sin(x * 4.2) * 0.018 + stagger
            let dailySpine = 0.5 + sin(x * 4.10 + topology) * (0.048 + 0.034 * appearance.topology)
                + sin(x * 7.15 - topology * 0.63) * 0.024 * (appearance.bend < 0.5 ? -1 : 1)
                + (x - 0.5) * (-0.075 + 0.15 * appearance.bend)
            let daily = dailySpine + (dailyLane - 0.5) * (0.66 + 0.14 * appearance.spacing)
                + sin(x * .pi * 2 * state.waveFrequency + phase + topology * (dailyLane - 0.5)) * (0.025 + 0.035 * state.turbulence)
                + depth * sin(x * 4.4 + topology) * (0.006 + 0.019 * state.depth)
            return legacy + (daily - legacy) * reveal
        }
        func point(_ x: Double) -> CGPoint {
            CGPoint(x: x * canvas.width - box.minX, y: center(x) * canvas.height - box.minY)
        }
        let path = CGMutablePath()
        let start = box.minX / canvas.width
        let step = box.width / canvas.width / 20
        path.move(to: point(start))
        // Static cubic samples preserve the classic S-spine and independently
        // staggered lanes; overscan never changes their visible-card spacing.
        for segment in 0..<20 {
            let x0 = start + Double(segment) * step, x1 = x0 + step
            let p0 = point(x0), p1 = point(x1)
            let slope0 = (center(x0 + 0.001) - center(x0 - 0.001)) / 0.002
            let slope1 = (center(x1 + 0.001) - center(x1 - 0.001)) / 0.002
            path.addCurve(to: p1,
                control1: CGPoint(x: p0.x + step * canvas.width / 3, y: p0.y + slope0 * step * canvas.height / 3),
                control2: CGPoint(x: p1.x - step * canvas.width / 3, y: p1.y - slope1 * step * canvas.height / 3))
        }
        return path
    }

    /// These strokes form a soft core and halo, rasterized together before motion.
    private static func softMaskStrokes() -> [CAShapeLayer] {
        let levels = 28
        var accumulated = 0.0
        return (0..<levels).map { level in
            let distance = 1 - Double(level) / Double(levels - 1)
            let edge = min(max((distance - 0.23) / 0.30, 0), 1)
            let core = 1 - edge * edge * (3 - 2 * edge)
            let target = core * 0.72 + exp(-distance * distance * 3.5) * 0.17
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
            let previous = ribbon.animation(forKey: "current")
            guard refreshRate || previous?.speed != input.driftSpeed else { continue }
            // Animate one transform. Each lane follows a slightly different closed
            // orbit within its overscan; no path drawing is needed between frames.
            let drift = bounds.width * (0.080 + CGFloat(index % 3) * 0.012)
            let lift = bounds.height * (0.050 + CGFloat(index % 3) * 0.012)
            let animation = CAKeyframeAnimation(keyPath: "transform")
            animation.values = (0...12).map { step in
                let phase = 2 * CGFloat.pi * CGFloat(step % 12) / 12
                let x = sin(phase) * drift
                let y = sin(phase + CGFloat(index) * 0.71) * lift
                var transform = CATransform3DMakeTranslation(x, y, 0)
                transform = CATransform3DRotate(transform, sin(phase) * 0.024, 0, 0, 1)
                transform = CATransform3DScale(transform, 1, 1 + cos(phase) * 0.055, 1)
                return NSValue(caTransform3D: transform)
            }
            animation.calculationMode = .linear
            animation.duration = 6.0 + Double(index) * 0.65
            animation.repeatCount = .infinity
            animation.speed = input.driftSpeed
            let now = ribbon.convertTime(CACurrentMediaTime(), from: nil)
            if let previous, previous.speed != animation.speed {
                // Only drift changes speed. A colour sweep stays on the window clock.
                let elapsed = (now - previous.beginTime) * Double(previous.speed) + previous.timeOffset
                animation.beginTime = now
                animation.timeOffset = elapsed.truncatingRemainder(dividingBy: animation.duration)
            } else {
                animation.beginTime = previous?.beginTime ?? now
                animation.timeOffset = previous?.timeOffset ?? Double(index) * 0.9
            }
            animation.preferredFrameRateRange = CAFrameRateRange(minimum: input.rate, maximum: input.rate, preferred: input.rate)
            ribbon.add(animation, forKey: "current")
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

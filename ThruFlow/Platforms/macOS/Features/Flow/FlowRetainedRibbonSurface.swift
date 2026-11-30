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
    private let travel = CALayer()
    private var ribbons: [CAGradientLayer] = []
    private var channels: [CALayer] = []
    private var highlights: [[CAGradientLayer]] = []
    private var masks: [[CAShapeLayer]] = []
    private var input: FlowRetainedRibbonInput?
    private var lastSize = CGSize.zero
    private var frozen = false
    private var impulseAt: Date?

    /// Stable native layers also let presentation tests inspect the retained
    /// trajectories without adding a display callback or release telemetry.
    var downstreamAnimationLayers: [CALayer] { highlights.flatMap { $0 } }

    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.addSublayer(motion)
        setAccessibilityElement(false)
        travel.name = "flow-ribbon-travel"
        for index in 0..<7 {
            let ribbon = CAGradientLayer()
            let mask = CALayer()
            let strokes = Self.softMaskStrokes()
            strokes.forEach { mask.addSublayer($0) }
            ribbon.mask = mask
            ribbon.startPoint = CGPoint(x: 0, y: 0.5)
            ribbon.endPoint = CGPoint(x: 1, y: 0.5)
            ribbon.locations = [0, 0.18, 0.5, 0.82, 1]
            ribbon.shouldRasterize = true
            ribbon.name = "flow-ribbon-base-\(index)"
            motion.addSublayer(ribbon)
            ribbons.append(ribbon)
            masks.append(strokes)

            let channel = CALayer()
            channel.name = "flow-ribbon-channel-\(index)"
            let packets = (0..<2).map { packetIndex in
                let packet = CAGradientLayer()
                packet.name = "flow-ribbon-highlight-\(index)-\(packetIndex)"
                packet.type = .radial
                packet.startPoint = CGPoint(x: 0.5, y: 0.5)
                packet.endPoint = CGPoint(x: 1, y: 1)
                packet.locations = [0, 0.24, 0.65, 1]
                packet.shouldRasterize = true
                channel.addSublayer(packet)
                return packet
            }
            channels.append(channel)
            highlights.append(packets)
            travel.addSublayer(channel)
        }
        // Traveling textures stay outside the rasterized base ribbon trees.
        // Moving them therefore never invalidates a ribbon's static mask cache.
        motion.addSublayer(travel)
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
        installMotionIfNeeded(refreshRate: previous?.rate != next.rate || geometryChanged)
        let visible = window?.isVisible != false && window?.isMiniaturized != true && (window?.occlusionState.contains(.visible) ?? true)
        let pause = next.paused || !visible
        let now = CACurrentMediaTime()
        setSpeed(pause ? 0 : 1, on: motion, at: now)
        frozen = pause
        if pause { removeFiniteTransitions() }
        let desired: Float = next.breakStyle == .long ? 0.30 : next.breakStyle == .regular ? 0.44 : next.active ? Float(0.95 + next.state.progress * 0.8) : Float(0.28 + next.state.progress * 0.22)
        for ribbon in ribbons { setSpeed(desired, on: ribbon, at: now) }
        let downstreamSpeed: Float = next.breakStyle == .long ? 0.55 : next.breakStyle == .regular ? 0.78
            : next.active ? Float(2.0 + next.state.progress * 0.65) : Float(1.0 + next.state.progress * 0.25)
        for channel in channels { setSpeed(downstreamSpeed, on: channel, at: now) }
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
        travel.frame = bounds
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        for index in 0..<7 {
            let ribbon = ribbons[index]
            let strokes = masks[index]
            let box = CGRect(x: -size.width * 0.20, y: -size.height * 0.28, width: size.width * 1.40, height: size.height * 1.56)
            ribbon.frame = box
            ribbon.rasterizationScale = scale
            ribbon.contentsScale = scale
            ribbon.mask?.frame = ribbon.bounds
            let path = ribbonPath(index: index, canvas: size, box: box, state: input.state, appearance: appearance)
            let depth = index % 3
            let legacyScale = [1.30, 0.92, 0.58][depth]
            let dailyScale = [1.20, 0.98, 0.78][depth]
            // Keep the soft shoulder shorter than the distance between lanes.
            // A bright narrow core remains legible instead of merging all seven
            // cached gradients into one opaque atmospheric band.
            let legacyWidth = (0.050 + 0.014 * input.state.volume) * legacyScale
            let dailyWidth = (0.052 + 0.016 * input.state.volume) * dailyScale
            let width = size.height * (legacyWidth + (dailyWidth - legacyWidth) * reveal)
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
            let classic = ["#5266C7", "#28B9CF", "#8E69D0", "#3F8CCF"]
            let source = NSColor(Color(hex: input.colors[index])).usingColorSpace(.sRGB) ?? .systemBlue
            let strength = (input.dark ? [0.78, 0.92, 0.86] : [0.70, 0.85, 0.78])[depth]
                * (1 + input.state.progress * 0.10)
            let previousColors = ribbon.presentation()?.colors ?? ribbon.colors
            let gradientColors = [0.45, 0.82, 1.0, 0.85, 0.45].enumerated().map { stop, alpha in
                let neutral = NSColor(Color(hex: classic[(index + stop) % classic.count]))
                let mixed = neutral.blended(withFraction: reveal, of: source) ?? source
                let lit = mixed.blended(withFraction: input.dark ? 0.08 : 0.06,
                                       of: input.dark ? .white : background) ?? mixed
                return lit.withAlphaComponent(strength * alpha).cgColor
            }
            ribbon.colors = gradientColors
            let channel = channels[index]
            channel.frame = box
            channel.opacity = ribbon.opacity
            for (packetIndex, packet) in highlights[index].enumerated() {
                let tint = NSColor(cgColor: gradientColors[2]) ?? source
                let glint = tint.blended(withFraction: input.dark ? 0.58 : 0.20,
                                         of: input.dark ? .white : .black) ?? tint
                let length = max(14, min(30, size.width * (packetIndex == 0 ? 0.035 : 0.024)))
                packet.bounds = CGRect(x: 0, y: 0, width: length, height: max(4, width * 0.38))
                packet.position = CGPoint(x: 0, y: box.height / 2)
                packet.contentsScale = scale
                packet.rasterizationScale = scale
                packet.colors = [glint.withAlphaComponent(0.92).cgColor,
                                 glint.withAlphaComponent(0.64).cgColor,
                                 tint.withAlphaComponent(0.16).cgColor,
                                 tint.withAlphaComponent(0).cgColor]
            }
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

    /// A short faint halo surrounds a defined luminous filament. Only these
    /// seven static masks are rasterized on a semantic or geometry change.
    private static func softMaskStrokes() -> [CAShapeLayer] {
        let coverage = [0.006, 0.018, 0.050, 0.16, 0.50, 0.85, 0.96]
        var accumulated = 0.0
        return coverage.map { target in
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
            if refreshRate || ribbon.animation(forKey: "current") == nil {
                let previous = ribbon.animation(forKey: "current")
                let breath = CAKeyframeAnimation(keyPath: "opacity")
                breath.values = [1.0, 0.94, 1, 0.97, 1].map { $0 * Double(ribbon.opacity) }
                breath.keyTimes = [0, 0.25, 0.5, 0.75, 1]
                breath.calculationMode = .cubic
                breath.duration = 12 + Double(index) * 1.35
                let group = CAAnimationGroup()
                group.animations = [breath]
                group.duration = breath.duration
                group.repeatCount = .infinity
                group.beginTime = previous?.beginTime ?? ribbon.convertTime(CACurrentMediaTime(), from: nil)
                group.timeOffset = previous?.timeOffset ?? Double(index) * 1.7
                group.preferredFrameRateRange = frameRate(input)
                ribbon.add(group, forKey: "current")
            }
            guard let path = masks[index].first?.path else { continue }
            for (packetIndex, packet) in highlights[index].enumerated() {
                guard refreshRate || packet.animation(forKey: "downstream") == nil else { continue }
                let previous = packet.animation(forKey: "downstream")
                let position = CAKeyframeAnimation(keyPath: "position")
                position.path = path
                position.calculationMode = .paced
                position.rotationMode = .rotateAuto
                let opacity = CAKeyframeAnimation(keyPath: "opacity")
                opacity.values = [0, 0.88, 0.88, 0]
                opacity.keyTimes = [0, 0.10, 0.90, 1]
                let group = CAAnimationGroup()
                group.duration = 10.5 + Double(index) * 0.65
                position.duration = group.duration
                opacity.duration = group.duration
                group.animations = [position, opacity]
                group.repeatCount = .infinity
                group.beginTime = previous?.beginTime ?? packet.convertTime(CACurrentMediaTime(), from: nil)
                group.timeOffset = previous?.timeOffset ?? Double(index) * 0.71 + Double(packetIndex) * group.duration / 2
                group.preferredFrameRateRange = frameRate(input)
                packet.add(group, forKey: "downstream")
            }
        }
    }

    private func frameRate(_ input: FlowRetainedRibbonInput) -> CAFrameRateRange {
        CAFrameRateRange(minimum: input.rate, maximum: input.rate, preferred: input.rate)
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

#if os(macOS) || os(iOS)
import Foundation
import QuartzCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The common retained layer tree. Native views only supply size, scale and lifecycle.
@MainActor
final class FlowRetainedRibbonRenderer {
    private let root: CALayer
    private let motion = CALayer()
    private var ribbons: [CAGradientLayer] = []
    private var masks: [[CAShapeLayer]] = []
    private var input: FlowRetainedRibbonInput?
    private var bounds = CGRect.zero
    private var contentsScale: CGFloat = 2
    private var frozen = false
    private var suspended = false
    private var impulseAt: Date?
    // Two viewport widths repeat; another viewport and both overscan margins
    // keep the moving strip's ends outside the card throughout its full loop.
    private static let stripStart = -FlowRibbonTrajectory.period - 0.2
    private static let stripLength = FlowRibbonTrajectory.period + 1.4
    private static let transportPositions: [CGFloat] = (0...68).map { CGFloat($0) / 68 }

    init(root: CALayer) {
        self.root = root
        root.masksToBounds = true
        root.addSublayer(motion)
        for _ in 0..<7 {
            let ribbon = CAGradientLayer()
            let mask = CALayer()
            let strokes = Self.softMaskStrokes()
            strokes.forEach { mask.addSublayer($0) }
            mask.shouldRasterize = true
            ribbon.mask = mask
            ribbon.startPoint = CGPoint(x: 0, y: 0.5)
            ribbon.endPoint = CGPoint(x: 1, y: 0.5)
            ribbon.locations = Self.transportPositions.map { NSNumber(value: Double($0)) }
            ribbon.shouldRasterize = true
            motion.addSublayer(ribbon)
            ribbons.append(ribbon)
            masks.append(strokes)
        }
    }

    func layout(bounds: CGRect, scale: CGFloat) {
        guard self.bounds != bounds || contentsScale != scale else { return }
        self.bounds = bounds
        contentsScale = scale
        renderGeometry(animated: false)
        installMotionIfNeeded(refreshRate: true)
    }

    func resume() {
        guard suspended else { return }
        suspended = false
        guard let current = input else { return }
        frozen = current.paused
        setSpeed(frozen ? 0 : 1, on: motion, at: CACurrentMediaTime())
        syncTransient(now: .now)
    }

    func update(_ next: FlowRetainedRibbonInput) {
        let previous = input
        guard previous != next else { return }
        input = next
        // Starting or pausing changes transport speed, not the ribbon paths.
        // Rebuild the cached planes only when growth or the focus mode changes.
        let reshapes = previous?.state.progress != next.state.progress ||
            previous?.state.waveFrequency != next.state.waveFrequency ||
            previous?.state.turbulence != next.state.turbulence
        if previous?.rate != next.rate { installMotionIfNeeded(refreshRate: true) }
        else { installMotionIfNeeded(refreshRate: false) }
        // The dashboard observes native presentation and viewport eligibility.
        let pause = next.paused || suspended
        let now = CACurrentMediaTime()
        setSpeed(pause ? 0 : 1, on: motion, at: now)
        frozen = pause
        if pause { removeFiniteTransitions() }
        if reshapes || previous?.seed != next.seed || previous?.colors != next.colors || previous?.dark != next.dark {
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
        suspended = true
        setSpeed(0, on: motion, at: CACurrentMediaTime())
        frozen = true
        motion.removeAnimation(forKey: "reaction")
        removeFiniteTransitions()
    }

    private func removeFiniteTransitions() {
        root.removeAnimation(forKey: "backgroundColor")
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
        let reveal = input.state.identityReveal
        let background = input.dark ? FlowRibbonColor(red: 0.030 - 0.004 * reveal, green: 0.043 - 0.005 * reveal, blue: 0.078 - 0.008 * reveal, alpha: 1) : FlowRibbonColor(red: 0.91 + 0.015 * reveal, green: 0.93 + 0.01 * reveal, blue: 0.96 + 0.005 * reveal, alpha: 1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let previousBackground = root.presentation()?.backgroundColor ?? root.backgroundColor
        root.backgroundColor = background.cgColor
        if animated, let previousBackground {
            let transition = CABasicAnimation(keyPath: "backgroundColor")
            transition.fromValue = previousBackground; transition.toValue = background.cgColor
            transition.duration = 0.8
            transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            root.add(transition, forKey: "backgroundColor")
        }
        motion.frame = bounds
        // Limit the offscreen strip width on large Retina windows. The active
        // viewport is only a fraction of each overscanned repeating texture.
        let scale = min(contentsScale, 8_192 / (size.width * Self.stripLength))
        for index in 0..<7 {
            let ribbon = ribbons[index]
            let colors = Self.transportPositions.map { position in
                palette.transportedColor(at: Self.stripStart + Double(position) * Self.stripLength,
                                         lane: index, state: input.state, dark: input.dark, background: background)
            }
            let changed = (ribbon.colors as? [CGColor]) != colors
            let ongoing = ribbon.animation(forKey: "palette") as? CAKeyframeAnimation
            let previousColors = (ribbon.presentation()?.colors ?? ribbon.colors) as? [CGColor]
            // Geometry, hue and brightness share this one cached strip. Its
            // translation carries all three through the viewport together.
            ribbon.shouldRasterize = true
            let now = ribbon.convertTime(CACurrentMediaTime(), from: nil)
            if changed || ongoing != nil {
                ribbon.colors = colors
                let startColors = sweepsPalette ? previousColors : (ongoing?.values?.first as? [CGColor] ?? previousColors)
                if animated, let startColors, startColors.count == colors.count {
                    // Retain the original palette deadline and sweep progress.
                    // Reproject its material positions if growth or speed changes;
                    // only the future part of these retained frames will play.
                    let began = sweepsPalette ? now : ongoing?.beginTime ?? now
                    let duration = sweepsPalette ? FlowPaletteTransition.duration : ongoing?.duration ?? FlowPaletteTransition.duration
                    let transition = paletteSweep(from: startColors, to: colors, ribbon: ribbon,
                                                  at: began, duration: duration)
                    transition.beginTime = began
                    transition.preferredFrameRateRange = CAFrameRateRange(minimum: input.rate, maximum: input.rate, preferred: input.rate)
                    ribbon.add(transition, forKey: "palette")
                } else {
                    ribbon.removeAnimation(forKey: "palette")
                }
            }
            guard reshapes else { continue }
            let strokes = masks[index]
            let previousBox = ribbon.frame
            let canvasPath = ribbonPath(index: index, canvas: size, state: input.state)
            let depth = index % 3
            let legacyScale = [1.30, 0.92, 0.58][depth]
            let dailyScale = [1.20, 0.98, 0.78][depth]
            let legacyWidth = (0.070 + 0.035 * input.state.volume) * legacyScale
            let dailyWidth = (0.044 + 0.022 * input.state.volume) * dailyScale
            let width = size.height * 4 * (legacyWidth + (dailyWidth - legacyWidth) * reveal)
            // Fit the raster to this lane's actual halo instead of allocating a
            // full-height transparent texture for every wide periodic strip.
            var extent = canvasPath.boundingBoxOfPath.insetBy(dx: 0, dy: -width / 2 - 2 / scale)
            if animated, previousBox.width > 0 {
                // Both endpoints of the finite path/width interpolation must fit
                // the texture; otherwise a shrinking lane could clip its old halo.
                extent = extent.union(previousBox)
            }
            let minY = floor(extent.minY * scale) / scale
            let box = CGRect(x: size.width * Self.stripStart, y: minY,
                             width: size.width * Self.stripLength, height: ceil(extent.maxY * scale) / scale - minY)
            ribbon.frame = box
            ribbon.rasterizationScale = scale
            ribbon.contentsScale = scale
            ribbon.mask?.frame = ribbon.bounds
            ribbon.mask?.rasterizationScale = scale
            var offset = CGAffineTransform(translationX: -box.minX, y: -box.minY)
            let halo = canvasPath.copy(using: &offset) ?? canvasPath
            let silk = filamentPath(along: halo, width: width, canvasWidth: size.width, lane: index)
            ribbon.opacity = index == 6 ? Float(reveal) : 1
            for (level, stroke) in strokes.enumerated() {
                let path = level < Self.haloLayers ? halo : silk
                var previousPath = stroke.presentation()?.path ?? stroke.path
                if let oldPath = previousPath {
                    // Keep the former path in canvas coordinates when the fitted
                    // texture's local origin changes during a growth transition.
                    var shift = CGAffineTransform(translationX: previousBox.minX - box.minX,
                                                  y: previousBox.minY - box.minY)
                    previousPath = oldPath.copy(using: &shift)
                }
                let previousWidth = stroke.presentation()?.lineWidth ?? stroke.lineWidth
                stroke.frame = ribbon.bounds
                stroke.contentsScale = scale
                stroke.path = path
                if level < Self.haloLayers {
                    stroke.lineWidth = width * (1 - 0.8 * Double(level) / Double(Self.haloLayers - 1))
                } else {
                    stroke.lineWidth = level == Self.haloLayers ? min(2.8, width * 0.08) : min(1.0, width * 0.035)
                }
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

    private func ribbonPath(index: Int, canvas: CGSize, state: FlowVisualState) -> CGPath {
        func center(_ x: Double) -> Double { FlowRibbonTrajectory.center(at: x, lane: index, state: state) }
        func point(_ x: Double) -> CGPoint {
            CGPoint(x: x * canvas.width, y: center(x) * canvas.height)
        }
        let path = CGMutablePath()
        let segments = 68
        let step = Self.stripLength / Double(segments)
        path.move(to: point(Self.stripStart))
        // Deterministic cubic samples are computed once per semantic change.
        // Integer harmonics have matching value and tangent across each repeat.
        for segment in 0..<segments {
            let x0 = Self.stripStart + Double(segment) * step, x1 = x0 + step
            let p0 = point(x0), p1 = point(x1)
            let slope0 = (center(x0 + 0.001) - center(x0 - 0.001)) / 0.002
            let slope1 = (center(x1 + 0.001) - center(x1 - 0.001)) / 0.002
            path.addCurve(to: p1,
                control1: CGPoint(x: p0.x + step * canvas.width / 3, y: p0.y + slope0 * step * canvas.height / 3),
                control2: CGPoint(x: p1.x - step * canvas.width / 3, y: p1.y - slope1 * step * canvas.height / 3))
        }
        return path
    }

    /// Fold a fan of fine threads through the centerline. Offsets repeat at
    /// exactly the same material distance as the gradient and broad glow.
    /// Both thread strokes share one path, computed only on a geometry change.
    private func filamentPath(along halo: CGPath, width: CGFloat, canvasWidth: CGFloat, lane: Int) -> CGPath {
        let threads = CGMutablePath()
        let radians = 2 * CGFloat.pi / (canvasWidth * FlowRibbonTrajectory.period)
        let shift = CGFloat(lane) * 0.85
        for index in -3...3 {
            let depth = CGFloat(index) / 3
            func offset(_ point: CGPoint) -> CGPoint {
                let phase = point.x * radians + shift
                let fold = sin(phase) * 0.22 + sin(2 * phase + depth * 0.65) * 0.07
                return CGPoint(x: point.x, y: point.y + depth * width * fold)
            }
            halo.applyWithBlock { pointer in
                let element = pointer.pointee
                let p = element.points
                switch element.type {
                case .moveToPoint:
                    threads.move(to: offset(p[0]))
                case .addCurveToPoint:
                    threads.addCurve(to: offset(p[2]), control1: offset(p[0]), control2: offset(p[1]))
                default:
                    break
                }
            }
        }
        return threads
    }

    private func paletteSweep(from old: [CGColor], to new: [CGColor], ribbon: CAGradientLayer,
                              at now: CFTimeInterval, duration sweepDuration: CFTimeInterval) -> CAKeyframeAnimation {
        let current = ribbon.animation(forKey: "current")
        let elapsed = current.map { (now - $0.beginTime) * Double($0.speed) + $0.timeOffset } ?? 0
        let duration = current?.duration ?? 1
        let speed = Double(current?.speed ?? 0)
        let animation = FlowRibbonPalette.sweep(from: old, to: new, positions: Self.transportPositions) { position, progress in
            let travel = FlowRibbonTrajectory.period * (elapsed + progress * sweepDuration * speed) / duration
            let materialX = Self.stripStart + Double(position) * Self.stripLength
            return CGFloat(FlowRibbonTrajectory.viewportX(materialX: materialX, travel: travel))
        }
        animation.duration = sweepDuration
        return animation
    }

    private static let haloLayers = 10

    /// The bloom and two filament weights are rasterized together before motion.
    private static func softMaskStrokes() -> [CAShapeLayer] {
        var accumulated = 0.0
        return (0..<(haloLayers + 2)).map { level in
            let target: Double
            if level < haloLayers {
                let distance = 1 - 0.8 * Double(level) / Double(haloLayers - 1)
                target = exp(-distance * distance * 3.8) * 0.58
            } else {
                target = level == haloLayers ? 0.69 : 0.93
            }
            let alpha = (target - accumulated) / (1 - accumulated)
            accumulated = target
            let stroke = CAShapeLayer()
            stroke.fillColor = nil
            stroke.strokeColor = FlowRibbonColor.white.withAlphaComponent(alpha).cgColor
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
            // Sliding a seamless sampled wave changes the bend at every visible
            // x coordinate. The cached colours and halo follow that same bend;
            // there is no rocking transform or per-frame mask/path animation.
            let animation = CABasicAnimation(keyPath: "transform.translation.x")
            animation.fromValue = 0
            animation.toValue = bounds.width * FlowRibbonTrajectory.period
            animation.timingFunction = CAMediaTimingFunction(name: .linear)
            animation.duration = 18.0 + Double(index) * 0.9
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
        var reverse = false
        if let interaction, isApplicable(interaction, style: input.breakStyle) {
            let candidate = FlowStreamReactionTiming.duration(for: interaction.kind)
            if now.timeIntervalSince(interaction.occurredAt) <= candidate {
                start = interaction.occurredAt
                duration = candidate
                switch interaction.kind {
                case .requested: reverse = true
                case .started(isLong: false): strength = 0.11
                case .started(isLong: true): strength = 0.18
                }
            }
        }
        motion.removeAnimation(forKey: "reaction")
        guard !frozen, let start, now.timeIntervalSince(start) >= 0, now.timeIntervalSince(start) < duration else { return }
        let pulse = CAKeyframeAnimation(keyPath: reverse ? "transform.translation.x" : "transform.scale.y")
        if reverse {
            pulse.values = [0, -0.07 * bounds.width, 0]
        } else {
            pulse.values = [1, 1 + strength, 1]
        }
        pulse.keyTimes = [0, 0.5, 1]
        pulse.duration = duration
        pulse.timeOffset = now.timeIntervalSince(start)
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        pulse.preferredFrameRateRange = CAFrameRateRange(minimum: input.rate, maximum: input.rate, preferred: input.rate)
        motion.add(pulse, forKey: "reaction")
    }
}

/// Periodic stream samples shared by every retained client. The day can select
/// palette colours, but never creates a different movement trajectory.
nonisolated enum FlowRibbonTrajectory {
    static let period = 2.0

    static func center(at x: Double, lane index: Int, state: FlowVisualState) -> Double {
        let phase = 2 * Double.pi * x / period
        let lanePhase = Double(index) * 0.91
        let reveal = state.identityReveal
        let legacyLane = Double(min(index, 5)) / 5
        let grownLane = Double(index) / 6
        let lane = (legacyLane - 0.5) * 0.49 * (1 - reveal) + (grownLane - 0.5) * 0.72 * reveal
        let spine = sin(phase - 0.35) * 0.085 + sin(phase * 2 + 0.7) * 0.035
        let stagger = bend(at: x, lane: index, state: state) * (0.035 + 0.040 * state.turbulence - 0.010 * reveal)
            + sin(phase * 4 - lanePhase * 0.63) * 0.020 * state.turbulence * state.detail
        let depth = (Double(index % 3) - 1) * sin(phase * 2 + lanePhase * 0.15) * (0.012 + 0.012 * state.depth)
        return 0.5 + lane + spine + stagger + depth
    }

    /// The same local bend controls the material's broad light crest.
    static func bend(at x: Double, lane: Int, state: FlowVisualState) -> Double {
        let phase = 2 * Double.pi * x / period
        // Blend periodic harmonics to retain the modes' existing wave character.
        let frequency = min(2, max(0, (state.waveFrequency - 0.5) * 2))
        let lower = floor(frequency)
        let blend = frequency - lower
        let lanePhase = Double(lane) * 0.91
        return sin(phase * (1 + lower) + lanePhase) * (1 - blend)
            + sin(phase * (2 + lower) + lanePhase) * blend
    }

    static func viewportX(materialX: Double, travel: Double) -> Double {
        let shifted = (materialX + travel + 0.5).truncatingRemainder(dividingBy: period)
        return (shifted < 0 ? shifted + period : shifted) - 0.5
    }
}

#endif

#if os(macOS)
import AppKit
import QuartzCore
import SwiftUI

/// Samples the two colour pairs and the daily lane colour used by the Flow shader.
/// The compositor retains these stops until the palette or day appearance changes.
struct FlowRibbonPalette {
    static let positions: [CGFloat] = (0...10).map { CGFloat($0) / 10 }
    // Frequencies 0.08 and 0.06 complete four and three waves in this interval.
    static let phasePeriod = 100 * Double.pi
    private let colors: [NSColor]
    private let rotation: Int

    init(hexes: [String], appearance: DailyFlowAppearance) {
        colors = hexes.map { NSColor(Color(hex: $0)).usingColorSpace(.sRGB) ?? .systemBlue }
        rotation = Int(appearance.paletteRotation * Double(colors.count))
    }

    func variesWithPhase(in lane: Int, state: FlowVisualState) -> Bool {
        guard state.identityReveal < 1 else { return false }
        let mix = laneMix(lane, state: state)
        return (mix < 1 && colors[0] != colors[1]) || (mix > 0 && colors[2] != colors[3])
    }

    func stops(for lane: Int, state: FlowVisualState, dark: Bool, background: NSColor, phase: Double = 0) -> [CGColor] {
        let daily = colors[(lane + rotation) % colors.count]
        let seed = Self.laneSeed(lane)
        let laneMix = laneMix(lane, state: state)
        let strength = (dark ? [0.48, 0.62, 0.72] : [0.24, 0.33, 0.42])[lane % 3] * (1 + state.progress * 0.10)
        return Self.positions.map { x in
            let first = Self.mix(colors[0], colors[1], 0.5 + 0.5 * sin(x * 4.8 + seed * 2 * .pi + phase * 0.08))
            let second = Self.mix(colors[2], colors[3], 0.5 + 0.5 * sin(x * 3.6 - seed * 4.2 - phase * 0.06))
            let early = Self.mix(first, second, laneMix)
            let selected = Self.mix(early, daily, state.identityReveal)
            let lit = Self.mix(selected, dark ? .white : background, dark ? 0.08 : 0.06)
            let edge = 1 - 0.55 * pow(abs(2 * x - 1), 1.5)
            return lit.withAlphaComponent(strength * edge).cgColor
        }
    }

    func colorCycle(for lane: Int, state: FlowVisualState, dark: Bool, background: NSColor) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: "colors")
        animation.values = (0...48).map { step in
            stops(for: lane, state: state, dark: dark, background: background,
                  phase: Self.phasePeriod * Double(step % 48) / 48)
        }
        animation.duration = Self.phasePeriod
        animation.repeatCount = .infinity
        animation.calculationMode = .linear
        return animation
    }

    private func laneMix(_ lane: Int, state: FlowVisualState) -> CGFloat {
        (CGFloat(min(lane, 5)) / 5 + state.progress * 0.45).truncatingRemainder(dividingBy: 1)
    }

    static func sweep(from old: [CGColor], to new: [CGColor]) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: "colors")
        let sources = old.map { NSColor(cgColor: $0) ?? .clear }
        let targets = new.map { NSColor(cgColor: $0) ?? .clear }
        animation.values = (0...12).map { step in
            let edge = 1.15 - 1.3 * CGFloat(step) / 12
            return positions.indices.map { index in
                let fraction = min(1, max(0, (positions[index] - edge + 0.15) / 0.30))
                return mix(sources[index], targets[index], fraction * fraction * (3 - 2 * fraction)).cgColor
            }
        }
        animation.duration = FlowPaletteTransition.duration
        animation.calculationMode = .linear
        return animation
    }

    private static func mix(_ from: NSColor, _ to: NSColor, _ fraction: CGFloat) -> NSColor {
        from.blended(withFraction: fraction, of: to) ?? to
    }

    private static func laneSeed(_ lane: Int) -> CGFloat {
        let x = (CGFloat(lane + 1) * 123.34).truncatingRemainder(dividingBy: 1)
        let y = (3.7 * 456.21).truncatingRemainder(dividingBy: 1)
        let dot = x * (x + 45.32) + y * (y + 45.32)
        return ((x + dot) * (y + dot)).truncatingRemainder(dividingBy: 1)
    }
}
#endif

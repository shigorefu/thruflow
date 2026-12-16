#if os(macOS) || os(iOS)
import QuartzCore
import SwiftUI
#if os(macOS)
import AppKit
typealias FlowRibbonColor = NSColor
#else
import UIKit
typealias FlowRibbonColor = UIColor
#endif

/// Retained material colours use the existing palette pairs and daily lane colour.
/// The compositor carries these samples with the stream until semantic inputs change.
struct FlowRibbonPalette {
    private let colors: [FlowRibbonColor]
    private let rotation: Int

    init(hexes: [String], appearance: DailyFlowAppearance) {
        colors = hexes.map { Self.color(hex: $0) }
        rotation = Int(appearance.paletteRotation * Double(colors.count))
    }

    /// A periodic material-space palette. Hue and a broad light crest are
    /// baked into the same strip as the bend, including for a single Area.
    func transportedColor(at x: Double, lane: Int, state: FlowVisualState,
                          dark: Bool, background: FlowRibbonColor) -> CGColor {
        let daily = colors[(lane + rotation) % colors.count]
        let seed = Self.laneSeed(lane)
        let phase = 2 * Double.pi * x / FlowRibbonTrajectory.period
        let first = Self.mix(colors[0], colors[1], CGFloat(0.5 + 0.5 * sin(phase + Double(seed) * 2 * .pi)))
        let second = Self.mix(colors[2], colors[3], CGFloat(0.5 + 0.5 * sin(phase * 2 - Double(seed) * 4.2)))
        let early = Self.mix(first, second, laneMix(lane, state: state))
        let selected = Self.mix(early, daily, state.identityReveal)
        let crest = 0.5 + 0.5 * FlowRibbonTrajectory.bend(at: x, lane: lane, state: state)
        let lit = Self.mix(selected, dark ? .white : background, CGFloat((dark ? 0.06 : 0.04) + crest * 0.04))
        let strength = (dark ? [0.48, 0.62, 0.72] : [0.24, 0.33, 0.42])[lane % 3] * (1 + state.progress * 0.10)
        return lit.withAlphaComponent(strength * (0.80 + 0.35 * crest)).cgColor
    }

    private func laneMix(_ lane: Int, state: FlowVisualState) -> CGFloat {
        (CGFloat(min(lane, 5)) / 5 + state.progress * 0.45).truncatingRemainder(dividingBy: 1)
    }

    static func sweep(from old: [CGColor], to new: [CGColor], positions: [CGFloat],
                      viewportPosition: (CGFloat, Double) -> CGFloat) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: "colors")
        let sources = old.map { color(cgColor: $0) }
        let targets = new.map { color(cgColor: $0) }
        animation.values = (0...24).map { step in
            if step == 0 { return old }
            if step == 24 { return new }
            let progress = Double(step) / 24
            let edge = 1.3 * CGFloat(progress) - 0.15
            return positions.indices.map { index in
                let x = viewportPosition(positions[index], progress)
                let fraction = min(1, max(0, (edge - x + 0.15) / 0.30))
                return mix(sources[index], targets[index], fraction * fraction * (3 - 2 * fraction)).cgColor
            }
        }
        animation.duration = FlowPaletteTransition.duration
        animation.calculationMode = .linear
        return animation
    }

    private static func mix(_ from: FlowRibbonColor, _ to: FlowRibbonColor, _ fraction: CGFloat) -> FlowRibbonColor {
#if os(macOS)
        from.blended(withFraction: fraction, of: to) ?? to
#else
        var r0: CGFloat = 0, g0: CGFloat = 0, b0: CGFloat = 0, a0: CGFloat = 0
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        from.getRed(&r0, green: &g0, blue: &b0, alpha: &a0)
        to.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        return UIColor(red: r0 + (r1 - r0) * fraction,
                       green: g0 + (g1 - g0) * fraction,
                       blue: b0 + (b1 - b0) * fraction,
                       alpha: a0 + (a1 - a0) * fraction)
#endif
    }

    private static func color(hex: String) -> FlowRibbonColor {
#if os(macOS)
        NSColor(Color(hex: hex)).usingColorSpace(.sRGB) ?? .systemBlue
#else
        UIColor(Color(hex: hex))
#endif
    }

    private static func color(cgColor: CGColor) -> FlowRibbonColor {
#if os(macOS)
        NSColor(cgColor: cgColor) ?? .clear
#else
        UIColor(cgColor: cgColor)
#endif
    }

    private static func laneSeed(_ lane: Int) -> CGFloat {
        let x = (CGFloat(lane + 1) * 123.34).truncatingRemainder(dividingBy: 1)
        let y = (3.7 * 456.21).truncatingRemainder(dividingBy: 1)
        let dot = x * (x + 45.32) + y * (y + 45.32)
        return ((x + dot) * (y + dot)).truncatingRemainder(dividingBy: 1)
    }
}
#endif

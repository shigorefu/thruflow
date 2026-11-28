#if os(macOS)
import AppKit
import QuartzCore
import Testing
@testable import ThruFlow

@Suite(.serialized) @MainActor
struct FlowRetainedRibbonTests {
    @Test func repeatedInputKeepsExistingAnimationPhase() throws {
        let value = input()
        let (view, _, ribbons) = try fixture(value)
        let before = try ribbons.map { try #require($0.animation(forKey: "current")) }
        view.update(value)
        for (index, ribbon) in ribbons.enumerated() {
            let after = try #require(ribbon.animation(forKey: "current"))
            #expect(after.beginTime == before[index].beginTime)
            #expect(after.timeOffset == before[index].timeOffset)
            #expect(ribbon.shouldRasterize)
        }
    }

    @Test func hiddenPhaseFreezesAndResumesWithoutCatchingUp() throws {
        let (view, motion, _) = try fixture(input())
        view.update(input(paused: true))
        let now = CACurrentMediaTime()
        let frozen = motion.convertTime(now, from: nil)
        #expect(motion.speed == 0)
        #expect(motion.convertTime(now + 3_600, from: nil) == frozen)
        view.update(input())
        let resumedAt = CACurrentMediaTime()
        let resumed = motion.convertTime(resumedAt, from: nil)
        #expect(abs(resumed - frozen) < 0.05)
        #expect(abs(motion.convertTime(resumedAt + 20, from: nil) - resumed - 20) < 0.001)
    }

    @Test func staticPresentationStillUpdatesPaletteAndGrowth() throws {
        let (view, motion, ribbons) = try fixture(input(blocks: 0, paused: true))
        let stroke = try firstStroke(ribbons[0])
        let beforeWidth = stroke.lineWidth
        let beforePath = try #require(stroke.path).boundingBoxOfPath
        let beforeColor = try #require(ribbons[0].colors?.dropFirst(2).first) as! CGColor
        view.update(input(blocks: 6.5, paused: true, color: "#30D5C8"))
        let afterColor = try #require(ribbons[0].colors?.dropFirst(2).first) as! CGColor
        #expect(stroke.lineWidth != beforeWidth || stroke.path?.boundingBoxOfPath != beforePath)
        #expect(beforeColor.alpha > 0)
        #expect(afterColor.alpha > 0)
        let beforeRGB = Array(try #require(beforeColor.components).prefix(3))
        let afterRGB = Array(try #require(afterColor.components).prefix(3))
        #expect(beforeRGB != afterRGB)
        #expect(motion.speed == 0)
        #expect(view.layer?.animation(forKey: "backgroundColor") == nil)
        #expect(ribbons.allSatisfy { $0.animation(forKey: "palette") == nil })
    }

    @Test func emptyDayHasSeparatedReadableRibbonsAcrossTheViewport() throws {
        for dark in [true, false] {
            let (view, motion, ribbons) = try fixture(emptyDayInput(dark: dark))
            let visible = ribbons.filter { $0.opacity > 0.01 }
            #expect(visible.count == 6)
            #expect(ribbons[6].opacity == 0)
            #expect(motion.speed == 0)
            #expect(try laneCenterSpan(visible) > view.bounds.height * 0.40)
            let columns = try contrastCoverage(view)
            // Inspect actual rendered cores, not transparent halo bounds.
            #expect(columns.allSatisfy { $0.occupancy > 0.25 && $0.span > 0.40 })
            #expect(columns.map { $0.span }.reduce(0, +) / CGFloat(columns.count) > 0.50)
        }
    }

    @Test func firstHalfBlockRevealsSeventhAndPreservesGrowth() throws {
        let (view, _, ribbons) = try fixture(emptyDayInput())
        let zero = try laneCenterSpan(ribbons.filter { $0.opacity > 0.01 })
        view.update(emptyDayInput(blocks: 0.5))
        #expect(ribbons[6].opacity > 0)
        #expect(ribbons[6].opacity < 1)
        let half = try laneCenterSpan(ribbons)
        #expect(half > zero)
        view.update(emptyDayInput(blocks: 6.5))
        #expect(ribbons[6].opacity == 1)
        #expect(try laneCenterSpan(ribbons) >= half)
        let strokes = try #require(ribbons[0].mask?.sublayers as? [CAShapeLayer])
        #expect(strokes.count >= 3)
        let widths = strokes.map(\.lineWidth)
        #expect(zip(widths, widths.dropFirst()).allSatisfy { pair in pair.0 > pair.1 })
        var coverage: CGFloat = 0
        for stroke in strokes {
            let alpha = try #require(stroke.strokeColor).alpha
            let next = coverage + (1 - coverage) * alpha
            #expect(next > coverage && next < 1)
            coverage = next
        }
        #expect(try #require(strokes.first?.strokeColor).alpha < 0.02)
        #expect(coverage > 0.70)
    }

    @Test func pausingClearsFiniteTransitionsAndRetainsContinuousLoops() throws {
        let (view, motion, ribbons) = try fixture(input())
        view.update(input(color: "#30D5C8"))
        #expect(ribbons[0].animation(forKey: "palette") != nil)
        #expect(try firstStroke(ribbons[0]).animation(forKey: "geometry") != nil)
        view.update(input(paused: true, color: "#30D5C8"))
        #expect(motion.speed == 0)
        #expect(view.layer?.animation(forKey: "backgroundColor") == nil)
        for ribbon in ribbons {
            #expect(ribbon.animation(forKey: "current") != nil)
            #expect(ribbon.animation(forKey: "palette") == nil)
            for stroke in ribbon.mask?.sublayers ?? [] {
                #expect(stroke.animation(forKey: "geometry") == nil)
                #expect(stroke.animation(forKey: "thickness") == nil)
            }
        }
    }

    @Test func confirmedBreakPulseClearsWhenRestEnds() throws {
        let cue = FlowBreakInteraction(sequence: 1, kind: .started(isLong: false), occurredAt: .now)
        let (view, motion, _) = try fixture(input(style: .regular, cue: cue))
        #expect(motion.animation(forKey: "reaction") != nil)
        view.update(input(style: .none, cue: cue))
        #expect(motion.animation(forKey: "reaction") == nil)
    }

    @Test func expiredBreakCueDoesNotReplayAfterHiddenTime() throws {
        let cue = FlowBreakInteraction(sequence: 1, kind: .started(isLong: true), occurredAt: .now.addingTimeInterval(-10))
        let (view, motion, _) = try fixture(input(paused: true, style: .long, cue: cue))
        view.update(input(style: .long, cue: cue))
        #expect(motion.animation(forKey: "reaction") == nil)
    }

    @Test func cadenceChangeKeepsLoopTimebase() throws {
        let (view, _, ribbons) = try fixture(input())
        let initial = try #require(ribbons[0].animation(forKey: "current"))
        #expect(initial.preferredFrameRateRange.preferred == 30)
        view.update(input(active: true))
        let active = try #require(ribbons[0].animation(forKey: "current"))
        #expect(active.preferredFrameRateRange.preferred == 60)
        #expect(active.beginTime == initial.beginTime)
        #expect(active.timeOffset == initial.timeOffset)
        view.update(input(active: true, lowPower: true))
        let limited = try #require(ribbons[0].animation(forKey: "current"))
        #expect(limited.preferredFrameRateRange.preferred == 30)
        #expect(limited.beginTime == initial.beginTime)
    }

    private func input(blocks: Double = 6.5, paused: Bool = false, color: String = "#0A84FF",
                       style: FlowStreamBreakStyle = .none, cue: FlowBreakInteraction? = nil,
                       active: Bool = false, lowPower: Bool = false) -> FlowRetainedRibbonInput {
        FlowRetainedRibbonInput(state: FlowVisualState(blocks: blocks, flowCount: 1, isActive: active, mode: .twentyFiveFive),
            seed: 42, colors: Array(repeating: color, count: 7), dark: true, active: active,
            breakStyle: style, interaction: cue, halfBlocks: Int(floor(max(0, blocks) * 2)),
            paused: paused, lowPower: lowPower)
    }

    private func fixture(_ value: FlowRetainedRibbonInput) throws -> (FlowRetainedRibbonView, CALayer, [CAGradientLayer]) {
        let view = FlowRetainedRibbonView(frame: CGRect(x: 0, y: 0, width: 720, height: 240))
        view.appearance = NSAppearance(named: value.dark ? .darkAqua : .aqua)
        view.update(value)
        let motion = try #require(view.layer?.sublayers?.first)
        let ribbons = try #require(motion.sublayers as? [CAGradientLayer])
        #expect(ribbons.count == 7)
        return (view, motion, ribbons)
    }

    private func firstStroke(_ ribbon: CAGradientLayer) throws -> CAShapeLayer {
        try #require(ribbon.mask?.sublayers?.first as? CAShapeLayer)
    }

    private var sampleFractions: [CGFloat] { [0.15, 0.35, 0.5, 0.65, 0.85] }

    private func emptyDayInput(blocks: Double = 0, dark: Bool = true) -> FlowRetainedRibbonInput {
        FlowRetainedRibbonInput(
            state: FlowVisualState(blocks: blocks, flowCount: blocks == 0 ? 0 : 1, isActive: false, mode: .twentyFiveFive),
            seed: 42,
            colors: FlowStreamPaletteLayout.ribbonColorHexes(palette: [], weights: [], ribbonCount: FlowVisualState.ribbonCount),
            dark: dark, active: false, breakStyle: .none, interaction: nil,
            halfBlocks: Int(floor(max(0, blocks) * 2)), paused: true, lowPower: false
        )
    }

    private func laneCenterSpan(_ ribbons: [CAGradientLayer]) throws -> CGFloat {
        let centers = try ribbons.map { ribbon in
            let stroke = try firstStroke(ribbon)
            return try #require(stroke.path).boundingBoxOfPath.midY + ribbon.frame.minY
        }
        return try #require(centers.max()) - #require(centers.min())
    }

    private func contrastCoverage(_ view: FlowRetainedRibbonView) throws -> [(occupancy: CGFloat, span: CGFloat)] {
        view.layoutSubtreeIfNeeded()
        view.layout()
        let layer = try #require(view.layer)
        layer.frame = view.bounds
        CATransaction.flush()
        let width = Int(view.bounds.width), height = Int(view.bounds.height)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        func context(_ width: Int, _ height: Int) throws -> CGContext {
            try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        }
        let bitmap = try context(width, height)
        layer.render(in: bitmap)
        let backdrop = try context(1, 1)
        backdrop.setFillColor(try #require(layer.backgroundColor))
        backdrop.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        let pixels = try #require(bitmap.data).assumingMemoryBound(to: UInt8.self)
        let background = try #require(backdrop.data).assumingMemoryBound(to: UInt8.self)
        return sampleFractions.map { fraction in
            let x = Int(CGFloat(width - 1) * fraction)
            let rows = (0..<height).filter { y in
                let offset = y * bitmap.bytesPerRow + x * 4
                return (0..<3).contains { abs(Int(pixels[offset + $0]) - Int(background[$0])) >= 12 }
            }
            return (CGFloat(rows.count) / CGFloat(height),
                    CGFloat((rows.last ?? 0) - (rows.first ?? 0)) / CGFloat(height))
        }
    }
}
#endif

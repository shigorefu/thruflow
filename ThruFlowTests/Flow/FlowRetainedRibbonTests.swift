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
            #expect(columns.allSatisfy { $0.occupancy > 0.06 && $0.span > 0.40 })
            #expect(columns.map { $0.span }.reduce(0, +) / CGFloat(columns.count) > 0.50)
        }
    }

    @Test func renderedCoresStaySlimAndSeparatedFromNeighboringRibbons() throws {
        for dark in [true, false] {
            for blocks in [0.0, 0.5, 1.0, 6.5] {
                let (view, _, _) = try fixture(emptyDayInput(blocks: blocks, dark: dark))
                let bitmap = try renderedBitmap(view)
                let columns = sampleFractions.map { bitmap.separatedCoreCount(at: $0) }
                // Allow local crossings, but require several slim, readable cores
                // separated by dark/background valleys across most of the card.
                #expect(columns.filter { $0 >= 4 }.count >= 4,
                        "blocks=\(blocks), dark=\(dark), separated cores=\(columns)")
                #expect(columns.allSatisfy { $0 >= 3 })
            }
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
        #expect(coverage > 0.70 && coverage < 0.98)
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

    @Test func retainedHighlightsTravelDownstreamOutsideTheCachedRibbonMasks() throws {
        let (view, motion, ribbons) = try fixture(input())
        let packets = view.downstreamAnimationLayers
        #expect(packets.count >= FlowVisualState.ribbonCount)
        #expect(Set(packets.compactMap { $0.superlayer?.name }).count == FlowVisualState.ribbonCount)
        for packet in packets {
            #expect(packet.shouldRasterize)
            #expect(packet.superlayer?.superlayer?.name == "flow-ribbon-travel")
            #expect(packet.superlayer?.superlayer?.superlayer === motion)
            let group = try #require(packet.animation(forKey: "downstream") as? CAAnimationGroup)
            #expect(group.repeatCount.isInfinite)
            #expect(group.preferredFrameRateRange.preferred == 30)
            let position = try #require(group.animations?.compactMap { $0 as? CAKeyframeAnimation }
                .first { $0.keyPath == "position" })
            let path = try #require(position.path)
            #expect(position.calculationMode == .paced)
            #expect(position.rotationMode == .rotateAuto)
            #expect(path.boundingBoxOfPath.width > view.bounds.width)
            #expect(abs(path.currentPoint.x - path.boundingBoxOfPath.maxX) < 0.01)
        }
        for ribbon in ribbons {
            let loop = try #require(ribbon.animation(forKey: "current") as? CAAnimationGroup)
            #expect(loop.animations?.compactMap { $0 as? CAPropertyAnimation }
                .allSatisfy { $0.keyPath == "opacity" } == true)
        }
    }

    @Test func downstreamTravelKeepsItsTimebaseAcrossCadenceChangesAndPauses() throws {
        let (view, _, _) = try fixture(input())
        let packets = view.downstreamAnimationLayers
        let before = try packets.map { try #require($0.animation(forKey: "downstream")) }
        view.update(input(active: true))
        for (index, packet) in packets.enumerated() {
            let active = try #require(packet.animation(forKey: "downstream"))
            #expect(active.preferredFrameRateRange.preferred == 60)
            #expect(active.beginTime == before[index].beginTime)
            #expect(active.timeOffset == before[index].timeOffset)
        }
        view.update(input(active: true, lowPower: true))
        for packet in packets {
            #expect(packet.animation(forKey: "downstream")?.preferredFrameRateRange.preferred == 30)
        }
        view.update(input(paused: true, active: true, lowPower: true))
        let now = CACurrentMediaTime()
        let frozen = packets.map { $0.convertTime(now, from: nil) }
        for (index, packet) in packets.enumerated() {
            #expect(packet.convertTime(now + 3_600, from: nil) == frozen[index])
            #expect(packet.animation(forKey: "downstream") != nil)
        }
        view.update(input(active: true, lowPower: true))
        let resumedAt = CACurrentMediaTime()
        for (index, packet) in packets.enumerated() {
            #expect(abs(packet.convertTime(resumedAt, from: nil) - frozen[index]) < 0.1)
        }
    }

    @Test func retainedBreathingAndTravelRespectTheSeventhRibbonReveal() throws {
        let (view, _, ribbons) = try fixture(emptyDayInput())
        func verifyReveal(_ reveal: Float) throws {
            let loop = try #require(ribbons[6].animation(forKey: "current") as? CAAnimationGroup)
            let opacity = try #require(loop.animations?.compactMap { $0 as? CAKeyframeAnimation }
                .first { $0.keyPath == "opacity" })
            let values = try #require(opacity.values as? [Double])
            #expect(values.allSatisfy { $0 >= 0 && $0 <= Double(reveal) + 0.0001 })
            #expect(abs((values.max() ?? -1) - Double(reveal)) < 0.0001)
            for packet in view.downstreamAnimationLayers where packet.superlayer?.name == "flow-ribbon-channel-6" {
                #expect(packet.superlayer?.opacity == reveal)
            }
        }
        try verifyReveal(0)
        view.update(emptyDayInput(blocks: 0.5))
        try verifyReveal(ribbons[6].opacity)
        #expect(ribbons[6].opacity > 0 && ribbons[6].opacity < 1)
        view.update(emptyDayInput(blocks: 6.5))
        try verifyReveal(1)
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
        let ribbons = try #require(motion.sublayers).compactMap { $0 as? CAGradientLayer }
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

    private struct RibbonBitmap {
        let width: Int
        let height: Int
        let pixels: [UInt8]
        let background: [UInt8]

        func contrast(at fraction: CGFloat) -> [CGFloat] {
            let x = Int(CGFloat(width - 1) * fraction)
            return (0..<height).map { y in
                let offset = (y * width + x) * 4
                return CGFloat((0..<3).map { abs(Int(pixels[offset + $0]) - Int(background[$0])) }.max() ?? 0)
            }
        }

        func separatedCoreCount(at fraction: CGFloat) -> Int {
            let raw = contrast(at: fraction)
            // A three-pixel filter suppresses bitmap quantization/antialias bumps.
            let profile = (0..<height).map { y -> CGFloat in
                let rows = max(0, y - 1)...min(height - 1, y + 1)
                return rows.reduce(0) { $0 + raw[$1] } / CGFloat(rows.count)
            }
            struct Peak { let row: Int; let contrast: CGFloat }
            var candidates: [Peak] = []
            let radius = max(6, height / 10)
            for y in 1..<(height - 1) {
                guard profile[y] >= 12, profile[y] >= profile[y - 1], profile[y] > profile[y + 1] else { continue }
                let left = profile[max(0, y - radius)...y].min() ?? 0
                let right = profile[y...min(height - 1, y + radius)].min() ?? 0
                let floor = max(left, right)
                let prominence = profile[y] - floor
                guard prominence >= 6 else { continue }
                let half = floor + prominence * 0.5
                var lower = y, upper = y
                while lower > 0, profile[lower - 1] > half { lower -= 1 }
                while upper < height - 1, profile[upper + 1] > half { upper += 1 }
                // Broad fuzzy bands can have local maxima too. Their half-
                // prominence width must not pass as a slim luminous core.
                guard CGFloat(upper - lower + 1) <= CGFloat(height) * 0.045 else { continue }
                candidates.append(Peak(row: y, contrast: profile[y]))
            }
            var selected: [Peak] = []
            for peak in candidates.sorted(by: { $0.contrast > $1.contrast }) {
                if selected.allSatisfy({ abs($0.row - peak.row) >= max(4, Int(CGFloat(height) * 0.02)) }) {
                    selected.append(peak)
                }
            }
            var separated: [Peak] = []
            for peak in selected.sorted(by: { $0.row < $1.row }) {
                if let previous = separated.last {
                    let valley = profile[previous.row...peak.row].min() ?? 0
                    if valley > min(previous.contrast, peak.contrast) * 0.6 {
                        if peak.contrast > previous.contrast { separated[separated.count - 1] = peak }
                        continue
                    }
                }
                separated.append(peak)
            }
            return separated.count
        }
    }

    private func renderedBitmap(_ view: FlowRetainedRibbonView) throws -> RibbonBitmap {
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
        return RibbonBitmap(width: width, height: height,
                            pixels: Array(UnsafeBufferPointer(start: pixels, count: width * height * 4)),
                            background: Array(UnsafeBufferPointer(start: background, count: 4)))
    }

    private func contrastCoverage(_ view: FlowRetainedRibbonView) throws -> [(occupancy: CGFloat, span: CGFloat)] {
        let bitmap = try renderedBitmap(view)
        return sampleFractions.map { fraction in
            let rows = bitmap.contrast(at: fraction).enumerated().compactMap { $0.element >= 12 ? $0.offset : nil }
            return (CGFloat(rows.count) / CGFloat(bitmap.height),
                    CGFloat((rows.last ?? 0) - (rows.first ?? 0)) / CGFloat(bitmap.height))
        }
    }
}
#endif

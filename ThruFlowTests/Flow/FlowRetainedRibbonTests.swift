#if os(macOS)
import AppKit
import Metal
import QuartzCore
import SwiftUI
import Testing
@testable import ThruFlow

@Suite(.serialized) @MainActor
struct FlowRetainedRibbonTests {
    @Test func nativeMetalPipelineLoadsWhenADeviceIsAvailable() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        // Resource failure otherwise selects a working SwiftUI fallback, which
        // can mask a broken native shader entry point or visible-function link.
        _ = try #require(MacFlowMetalResources.shared)
    }

    @Test func accessibilityReflectsCreditedFocusBeforeTheFirstHalfBlock() {
        for identifier in ["ja", "en", "ru", "zh-Hans", "zh-Hant"] {
            let locale = Locale(identifier: identifier)
            let empty = FlowStreamSurface.accessibilityValue(progress: 0, flowCount: 0, breakStyle: .none, locale: locale)
            let credited = FlowStreamSurface.accessibilityValue(progress: 0, flowCount: 1, breakStyle: .none, locale: locale)
            let rest = FlowStreamSurface.accessibilityValue(progress: 0, flowCount: 1, breakStyle: .regular, locale: locale)
            #expect(empty == String(localized: "まだFlowはありません", locale: locale))
            #expect(credited == String(localized: "小さなフロー", locale: locale))
            #expect(rest == String(localized: "休憩", locale: locale))
        }
    }

    @Test func mountedStreamUpdatesItsSpokenValueAtZeroBlocks() async throws {
        func stream(flowCount: Int, style: FlowStreamBreakStyle, locale: Locale) -> some View {
            FlowStreamView(blocks: 0, flowCount: flowCount, palette: [], paletteWeights: [],
                           dailySeed: 1, isActive: true, mode: .sprint, breakStyle: style,
                           breakInteraction: nil, isRenderingEnabled: false)
                .environment(\.locale, locale)
                // In-process NSHostingView tests have no external accessibility client.
                .environment(\.accessibilityEnabled, true)
        }
        func streamElement(in element: any NSAccessibilityProtocol) -> (any NSAccessibilityProtocol)? {
            if element.accessibilityIdentifier() == "flow.stream" { return element }
            for child in element.accessibilityChildren() ?? [] {
                if let child = child as? any NSAccessibilityProtocol,
                   let found = streamElement(in: child) { return found }
            }
            return nil
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 160),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: stream(flowCount: 0, style: .none, locale: Locale(identifier: "en")))
        window.contentView = host
        window.orderFront(nil)
        defer { window.close() }
        // Exercise the selected production shader host, including runtime locale
        // changes, rather than requiring the superseded ribbon NSView.
        for identifier in ["en", "ja", "ru", "zh-Hans", "zh-Hant"] {
            let locale = Locale(identifier: identifier)
            let cases: [(Int, FlowStreamBreakStyle, String)] = [
                (0, .none, String(localized: "まだFlowはありません", locale: locale)),
                (1, .none, String(localized: "小さなフロー", locale: locale)),
                (1, .regular, String(localized: "休憩", locale: locale)),
                (1, .long, String(localized: "長休憩", locale: locale))
            ]
            for (count, style, expected) in cases {
                host.rootView = stream(flowCount: count, style: style, locale: locale)
                host.layoutSubtreeIfNeeded()
                for _ in 0..<20 where streamElement(in: host)?.accessibilityValue() as? String != expected {
                    try await Task.sleep(for: .milliseconds(25))
                }
                let element = try #require(streamElement(in: host))
                #expect(element.isAccessibilityElement())
                #expect(element.accessibilityRole() == .image)
                #expect(element.accessibilityLabel() == String(localized: "今日のFlow", locale: locale))
                #expect(element.accessibilityValue() as? String == expected)
            }
        }
    }

    @Test func sharedRendererStartsAtZeroBlocksInPhoneAndTabletSizes() throws {
        for size in [CGSize(width: 360, height: 140), CGSize(width: 980, height: 240)] {
            let root = CALayer()
            root.bounds = CGRect(origin: .zero, size: size)
            let renderer = FlowRetainedRibbonRenderer(root: root)
            renderer.layout(bounds: root.bounds, scale: 2)
            renderer.update(input(blocks: 0, active: true, flowCount: 0))
            let motion = try #require(root.sublayers?.first)
            let ribbons = try #require(motion.sublayers as? [CAGradientLayer])
            #expect(motion.speed == 1)
            #expect(ribbons.prefix(6).allSatisfy { $0.opacity == 1 })
            #expect(ribbons[6].opacity == 0)
            #expect(ribbons.allSatisfy { $0.animation(forKey: "current")?.preferredFrameRateRange.preferred == 60 })
            #expect(try laneCenterSpan(Array(ribbons.prefix(6))) > size.height * 0.4)
        }
    }

    @Test func sharedRendererAttachmentFreezeKeepsPhaseWhenRemounted() throws {
        let root = CALayer()
        root.bounds = CGRect(x: 0, y: 0, width: 360, height: 140)
        let renderer = FlowRetainedRibbonRenderer(root: root)
        renderer.layout(bounds: root.bounds, scale: 3)
        renderer.update(input(blocks: 0, active: true, flowCount: 0))
        let motion = try #require(root.sublayers?.first)
        renderer.stop()
        let frozen = motion.convertTime(CACurrentMediaTime(), from: nil)
        #expect(motion.speed == 0)
        #expect(motion.convertTime(CACurrentMediaTime() + 3_600, from: nil) == frozen)
        renderer.resume()
        let resumed = motion.convertTime(CACurrentMediaTime(), from: nil)
        #expect(motion.speed == 1)
        #expect(abs(resumed - frozen) < 0.05)
    }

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

    @Test func growthMorphKeepsTheOutgoingHaloInsideItsRaster() throws {
        let (view, _, ribbons) = try fixture(input(blocks: 0))
        let previousFrames = ribbons.map(\.frame)
        view.update(input(blocks: 6.5))
        for (ribbon, previous) in zip(ribbons, previousFrames) {
            let stroke = try firstStroke(ribbon)
            #expect(stroke.animation(forKey: "geometry") != nil)
            #expect(ribbon.frame.minY <= previous.minY)
            #expect(ribbon.frame.maxY >= previous.maxY)
        }
    }

    @Test func pausingClearsFiniteTransitionsAndRetainsContinuousLoops() throws {
        let (view, motion, ribbons) = try fixture(input())
        view.update(input(blocks: 3.5, color: "#30D5C8"))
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

    @Test func bendsRepeatSeamlesslyAndTravelWithoutBecomingAVerticalBob() {
        for blocks in [0.0, 0.5, 6.5] {
            let state = FlowVisualState(blocks: blocks, flowCount: blocks == 0 ? 0 : 1,
                                        isActive: false, mode: .twentyFiveFive)
            for lane in 0..<7 {
                func center(_ x: Double) -> Double {
                    FlowRibbonTrajectory.center(at: x, lane: lane, state: state)
                }
                for x in [-0.2, 0, 0.35, 0.8, 1.2] {
                    #expect(abs(center(x) - center(x + FlowRibbonTrajectory.period)) < 0.0000001)
                    let epsilon = 0.0001
                    let firstSlope = (center(x + epsilon) - center(x - epsilon)) / (2 * epsilon)
                    let nextSlope = (center(x + FlowRibbonTrajectory.period + epsilon)
                        - center(x + FlowRibbonTrajectory.period - epsilon)) / (2 * epsilon)
                    #expect(abs(firstSlope - nextSlope) < 0.000001)
                }
                // At a fixed viewport, horizontal travel changes the local bend,
                // rather than applying one vertical displacement to the whole lane.
                let displacements = [0.0, 0.25, 0.5, 0.75, 1.0].map { center($0 + 0.4) - center($0) }
                #expect((displacements.max() ?? 0) - (displacements.min() ?? 0) > 0.02)
            }
        }
    }

    @Test func colorAndSoftMaskTravelTogetherOnOneRetainedStrip() throws {
        let (view, motion, ribbons) = try fixture(emptyDayInput())
        for ribbon in ribbons {
            let transport = try #require(ribbon.animation(forKey: "current") as? CABasicAnimation)
            #expect(transport.keyPath == "transform.translation.x")
            #expect(transport.fromValue as? Double == 0)
            #expect(transport.toValue as? Double == -Double(view.bounds.width) * FlowRibbonTrajectory.period)
            #expect(transport.repeatCount.isInfinite)
            #expect(transport.autoreverses == false)
            #expect(ribbon.animation(forKey: "colorCycle") == nil)
            #expect(ribbon.shouldRasterize)
            #expect(ribbon.mask?.shouldRasterize == true)
            for stroke in ribbon.mask?.sublayers ?? [] {
                #expect(stroke.animationKeys()?.isEmpty ?? true)
            }
        }
        #expect(motion.speed == 0)
        view.update(input(blocks: 0, color: "#E58C43", active: true))
        #expect(ribbons.allSatisfy { $0.animation(forKey: "colorCycle") == nil })
        #expect(ribbons.allSatisfy { $0.shouldRasterize })
    }

    @Test func dailySeedDoesNotRandomizeTheTravelingBends() throws {
        for blocks in [0.0, 6.5] {
            let (_, _, first) = try fixture(input(blocks: blocks, paused: true, seed: 1))
            let (_, _, second) = try fixture(input(blocks: blocks, paused: true, seed: 999))
            for (left, right) in zip(first, second) {
                let leftPath = try #require(firstStroke(left).path)
                let rightPath = try #require(firstStroke(right).path)
                #expect(CFEqual(leftPath, rightPath))
                #expect(left.frame == right.frame)
            }
        }
    }

    @Test func uniformAreaLightCrestFollowsTheModesLocalBend() throws {
        let palette = FlowRibbonPalette(hexes: Array(repeating: "#00D030", count: 7),
                                        appearance: DailyFlowAppearance(seed: 42))
        let samples = (0..<80).map { Double($0) * FlowRibbonTrajectory.period / 80 }
        for mode in [FlowMode.sprint, .twentyFiveFive, .fiftyTen, .adaptive] {
            let state = FlowVisualState(blocks: 0, flowCount: 1, isActive: true, mode: mode)
            for lane in 0..<6 {
                func bend(_ x: Double) -> Double { FlowRibbonTrajectory.bend(at: x, lane: lane, state: state) }
                let crest = try #require(samples.max { bend($0) < bend($1) })
                let trough = try #require(samples.min { bend($0) < bend($1) })
                let lit = palette.transportedColor(at: crest, lane: lane, state: state,
                                                  dark: true, background: .black)
                let dim = palette.transportedColor(at: trough, lane: lane, state: state,
                                                  dark: true, background: .black)
                #expect(lit.alpha > dim.alpha + 0.05)
            }
        }
    }

    @Test func stripColorsMatchAfterOneTravelLoopAtPhoneTabletAndMacSizes() throws {
        for size in [CGSize(width: 360, height: 140), CGSize(width: 720, height: 240),
                     CGSize(width: 980, height: 240)] {
            let root = CALayer()
            root.bounds = CGRect(origin: .zero, size: size)
            let renderer = FlowRetainedRibbonRenderer(root: root)
            renderer.layout(bounds: root.bounds, scale: 2)
            renderer.update(emptyDayInput())
            let ribbons = try #require(root.sublayers?.first?.sublayers as? [CAGradientLayer])
            for ribbon in ribbons.prefix(6) {
                let period = size.width * CGFloat(FlowRibbonTrajectory.period) / ribbon.bounds.width
                let samples: [CGFloat] = [0, 0.2, 0.4, 0.7, 0.9]
                for x in samples {
                    let position = (x * size.width - ribbon.frame.minX) / ribbon.bounds.width
                    let first = try gradientComponents(ribbon, at: position)
                    let next = try gradientComponents(ribbon, at: position + period)
                    #expect(zip(first, next).allSatisfy { pair in abs(pair.0 - pair.1) < 0.000001 })
                }
            }
        }
    }

    @Test func firstCreditedAreaRecolorsVisibleLanesAtZeroBlocks() throws {
        let (view, _, ribbons) = try fixture(emptyDayInput())
        view.update(input(blocks: 0, paused: true, color: "#FF1800"))
        let reds = try ribbons.prefix(6).map { ribbon in
            let stop = try #require((ribbon.colors as? [CGColor])?.first)
            return try #require(NSColor(cgColor: stop)?.usingColorSpace(.sRGB))
        }
        #expect(reds.allSatisfy { $0.redComponent > $0.greenComponent + 0.5 })
        view.update(input(blocks: 0, paused: true, color: "#00D030"))
        for ribbon in ribbons.prefix(6) {
            let stop = try #require((ribbon.colors as? [CGColor])?.first)
            let color = try #require(NSColor(cgColor: stop)?.usingColorSpace(.sRGB))
            #expect(color.greenComponent > color.redComponent + 0.5)
            #expect(ribbon.animation(forKey: "palette") == nil)
        }
    }

    @Test func paletteEntersFromRightWithoutChangingGeometryOrRestartingMotion() throws {
        let (view, _, ribbons) = try fixture(input(blocks: 0, color: "#FF1800", active: true))
        let ribbon = ribbons[0]
        let loop = try #require(ribbon.animation(forKey: "current"))
        view.update(input(blocks: 0, color: "#00D030", active: true))
        let transition = try #require(ribbon.animation(forKey: "palette") as? CAKeyframeAnimation)
        let frames = try #require(transition.values as? [[CGColor]])
        let middle = frames[frames.count / 2]
        let locations = try #require(ribbon.locations)
        let elapsed = (transition.beginTime - loop.beginTime) * Double(loop.speed) + loop.timeOffset
        let travel = FlowRibbonTrajectory.period * (elapsed + transition.duration / 2 * Double(loop.speed)) / loop.duration
        let viewportPositions = locations.map { location in
            let materialX = Double(ribbon.frame.minX + CGFloat(truncating: location) * ribbon.bounds.width)
                / Double(view.bounds.width)
            return FlowRibbonTrajectory.viewportX(materialX: materialX, travel: travel)
        }
        func nearestStop(to x: Double) throws -> CGColor {
            let index = try #require(viewportPositions.indices.min {
                abs(viewportPositions[$0] - x) < abs(viewportPositions[$1] - x)
            })
            return middle[index]
        }
        let leftStop = try nearestStop(to: 0.15)
        let rightStop = try nearestStop(to: 0.85)
        let left = try #require(NSColor(cgColor: leftStop)?.usingColorSpace(.sRGB))
        let right = try #require(NSColor(cgColor: rightStop)?.usingColorSpace(.sRGB))
        #expect(left.redComponent > left.greenComponent + 0.5)
        #expect(right.greenComponent > right.redComponent + 0.5)
        #expect(abs(transition.duration / Double(ribbon.speed) - FlowPaletteTransition.duration) < 0.001)
        #expect(try firstStroke(ribbon).animation(forKey: "geometry") == nil)
        #expect(ribbon.animation(forKey: "current")?.beginTime == loop.beginTime)
        view.update(input(blocks: 0, color: "#00D030", active: false))
        let continuingSweep = try #require(ribbon.animation(forKey: "palette"))
        #expect(ribbon.speed == 1)
        #expect(continuingSweep.beginTime == transition.beginTime)
        #expect(continuingSweep.duration == FlowPaletteTransition.duration)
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
        let elapsedBeforeChange = (active.beginTime - initial.beginTime) * Double(initial.speed) + initial.timeOffset
        #expect(abs(active.timeOffset - elapsedBeforeChange.truncatingRemainder(dividingBy: initial.duration)) < 0.001)
        #expect(active.speed > initial.speed)
        view.update(input(active: true, lowPower: true))
        let limited = try #require(ribbons[0].animation(forKey: "current"))
        #expect(limited.preferredFrameRateRange.preferred == 30)
        #expect(limited.beginTime == active.beginTime)
        #expect(limited.timeOffset == active.timeOffset)
    }

    private func input(blocks: Double = 6.5, paused: Bool = false, color: String = "#0A84FF",
                       style: FlowStreamBreakStyle = .none, cue: FlowBreakInteraction? = nil,
                       active: Bool = false, lowPower: Bool = false, flowCount: Int = 1,
                       seed: UInt64 = 42) -> FlowRetainedRibbonInput {
        FlowRetainedRibbonInput(state: FlowVisualState(blocks: blocks, flowCount: flowCount, isActive: active, mode: .twentyFiveFive),
            seed: seed, colors: Array(repeating: color, count: 7), dark: true, active: active,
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

    private func gradientComponents(_ ribbon: CAGradientLayer, at position: CGFloat) throws -> [CGFloat] {
        let colors = try #require(ribbon.colors as? [CGColor])
        let locations = try #require(ribbon.locations).map { CGFloat(truncating: $0) }
        try #require(colors.count == locations.count && colors.count >= 2)
        let upper = locations.firstIndex { $0 >= position } ?? locations.count - 1
        let lower = max(0, upper - 1)
        let fraction = upper == lower ? 0 : (position - locations[lower]) / (locations[upper] - locations[lower])
        let first = try #require(NSColor(cgColor: colors[lower])?.usingColorSpace(.sRGB))
        let next = try #require(NSColor(cgColor: colors[upper])?.usingColorSpace(.sRGB))
        let from = [first.redComponent, first.greenComponent, first.blueComponent, first.alphaComponent]
        let to = [next.redComponent, next.greenComponent, next.blueComponent, next.alphaComponent]
        return zip(from, to).map { pair in pair.0 + (pair.1 - pair.0) * fraction }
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

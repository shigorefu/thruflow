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
        let beforeColor = try #require(ribbons[0].colors?.dropFirst(2).first) as! CGColor
        view.update(input(blocks: 6.5, paused: true, color: "#30D5C8"))
        let afterColor = try #require(ribbons[0].colors?.dropFirst(2).first) as! CGColor
        #expect(stroke.lineWidth > beforeWidth)
        #expect(beforeColor.alpha > 0)
        #expect(afterColor.alpha > 0)
        let beforeRGB = Array(try #require(beforeColor.components).prefix(3))
        let afterRGB = Array(try #require(afterColor.components).prefix(3))
        #expect(beforeRGB != afterRGB)
        #expect(motion.speed == 0)
        #expect(view.layer?.animation(forKey: "backgroundColor") == nil)
        #expect(ribbons.allSatisfy { $0.animation(forKey: "palette") == nil })
    }

    @Test func fullGrowthSpreadsAcrossCanvasWithSoftShoulders() throws {
        let (view, _, ribbons) = try fixture(input(blocks: 0, paused: true))
        let quietHeight = try coveredHeight(ribbons)
        #expect(ribbons[6].opacity == 0)
        view.update(input(blocks: 6.5, paused: true))
        let fullHeight = try coveredHeight(ribbons)
        #expect(fullHeight > view.bounds.height * 0.75)
        #expect(fullHeight < view.bounds.height * 1.05)
        #expect(quietHeight < view.bounds.height * 0.35)
        let strokes = try #require(ribbons[0].mask?.sublayers as? [CAShapeLayer])
        #expect(strokes.count == 9)
        #expect(try #require(strokes.first?.strokeColor).alpha < 0.02)
        #expect(try #require(strokes.first).lineWidth > #require(strokes.last).lineWidth)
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
        view.update(value)
        let motion = try #require(view.layer?.sublayers?.first)
        let ribbons = try #require(motion.sublayers as? [CAGradientLayer])
        #expect(ribbons.count == 7)
        return (view, motion, ribbons)
    }

    private func firstStroke(_ ribbon: CAGradientLayer) throws -> CAShapeLayer {
        try #require(ribbon.mask?.sublayers?.first as? CAShapeLayer)
    }

    private func coveredHeight(_ ribbons: [CAGradientLayer]) throws -> CGFloat {
        let bounds = try ribbons.map { ribbon -> CGRect in
            let stroke = try firstStroke(ribbon)
            let path = try #require(stroke.path)
            return path.boundingBoxOfPath.insetBy(dx: -stroke.lineWidth / 2, dy: -stroke.lineWidth / 2)
                .offsetBy(dx: ribbon.frame.minX, dy: ribbon.frame.minY)
        }
        return bounds.reduce(CGRect.null) { $0.union($1) }.height
    }
}
#endif

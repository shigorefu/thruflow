#if os(macOS) || os(iOS)
import QuartzCore
import SwiftUI

/// Shared retained animation. SwiftUI supplies semantic changes only; Core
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
        let paused = reduceMotion || !isRenderingEnabled || sceneIsInactive || ProcessInfo.processInfo.arguments.contains("--uitesting")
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

    private var sceneIsInactive: Bool {
#if os(iOS)
        scenePhase != .active
#else
        false
#endif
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

#endif

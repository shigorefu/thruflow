//
//  FlowStreamView.swift
//  ThruFlow
//
//

import SwiftUI

enum MacFlowRenderer: String, CaseIterable, Identifiable {
    case main
    case custom
    case retained

    static let storageKey = "macFlowRendererComparison"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .main: "main"
        case .custom: "Мой"
        case .retained: "1.5.1"
        }
    }
}

struct FlowStreamView: View {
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

    @AppStorage(MacFlowRenderer.storageKey) private var renderer: MacFlowRenderer = .main

    @Environment(\.controlActiveState) private var controlActiveState
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var windowIsActive: Bool {
        controlActiveState == .key && scenePhase == .active
    }

    var body: some View {
        if renderer == .retained {
            FlowRetainedRibbonSurface(
                blocks: blocks,
                flowCount: flowCount,
                palette: palette,
                paletteWeights: paletteWeights,
                dailySeed: dailySeed,
                isActive: isActive,
                mode: mode,
                breakStyle: breakStyle,
                breakInteraction: breakInteraction,
                isRenderingEnabled: isRenderingEnabled
            )
            .equatable()
            .clipped()
        } else {
            shaderSurface
        }
    }

    private var shaderSurface: some View {
        FlowStreamSurface(
            blocks: blocks,
            flowCount: flowCount,
            palette: palette,
            paletteWeights: paletteWeights,
            dailySeed: dailySeed,
            isActive: isActive,
            mode: mode,
            breakStyle: breakStyle,
            breakInteraction: breakInteraction,
            isRenderingEnabled: isRenderingEnabled && windowIsActive,
            shaderFunctionName: renderer == .custom ? "flowStreamCustom" : "flowStream"
        )
        .equatable()
        .blur(radius: windowIsActive ? 0 : 8)
        .clipped()
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: windowIsActive)
    }
}

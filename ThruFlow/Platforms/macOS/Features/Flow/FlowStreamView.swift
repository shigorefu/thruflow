//
//  FlowStreamView.swift
//  ThruFlow
//
//

import SwiftUI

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

    var body: some View {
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
    }
}

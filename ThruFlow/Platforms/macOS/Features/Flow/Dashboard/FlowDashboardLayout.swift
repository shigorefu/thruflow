#if os(macOS)
import SwiftUI

/// The same four card identities survive compact/wide window transitions.
nonisolated struct FlowDashboardLayout: Layout {
    let width: CGFloat
    let height: CGFloat
    private let spacing: CGFloat = 16
    private let playerWidth: CGFloat = 320
    private let topHeight: CGFloat = 410

    var isWide: Bool { width >= 340 + spacing + playerWidth }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: width, height: frames(for: subviews).map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (card, frame) in zip(subviews, frames(for: subviews)) {
            card.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(for subviews: Subviews) -> [CGRect] {
        if isWide {
            let mainWidth = width - playerWidth - spacing
            let lowerHeight = max(340, height - topHeight - spacing)
            return [
                CGRect(x: 0, y: 0, width: mainWidth, height: topHeight),
                CGRect(x: mainWidth + spacing, y: 0, width: playerWidth, height: topHeight),
                CGRect(x: 0, y: topHeight + spacing, width: mainWidth, height: lowerHeight),
                CGRect(x: mainWidth + spacing, y: topHeight + spacing, width: playerWidth, height: lowerHeight)
            ]
        }
        let fit = ProposedViewSize(width: width, height: nil)
        let player = CGRect(x: 0, y: 0, width: width, height: max(360, subviews[1].sizeThatFits(fit).height))
        let stage = CGRect(x: 0, y: player.maxY + spacing, width: width, height: max(340, subviews[0].sizeThatFits(fit).height))
        let tasks = CGRect(x: 0, y: stage.maxY + spacing, width: width, height: subviews[2].sizeThatFits(fit).height)
        let statistics = CGRect(x: 0, y: tasks.maxY + spacing, width: width, height: 340)
        return [stage, player, tasks, statistics]
    }
}
#endif

#if os(iOS)
import SwiftUI

/// Keeps both cards mounted while changing between stacked and paired presentation.
nonisolated struct IOSStatisticsDailyDistributionLayout: Layout {
    let compact: Bool
    private var spacing: CGFloat { compact ? 6 : 16 }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = max(0, proposal.width ?? 650)
        let heights = cardSizes(width: width, subviews: subviews).map(\.height).filter { $0 > 0 }
        let height = compact
            ? heights.max() ?? 0
            : heights.reduce(0, +) + CGFloat(max(0, heights.count - 1)) * spacing
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = cardSizes(width: bounds.width, subviews: subviews)
        var offset: CGFloat = 0
        var hasPlacedVisibleCard = false
        for (index, subview) in subviews.enumerated() {
            let size = sizes[index]
            guard size.height > 0 else {
                subview.place(at: bounds.origin, anchor: .topLeading, proposal: .zero)
                continue
            }
            if hasPlacedVisibleCard { offset += spacing }
            subview.place(
                at: CGPoint(x: bounds.minX + (compact ? offset : 0), y: bounds.minY + (compact ? 0 : offset)),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: size.width, height: compact ? bounds.height : size.height)
            )
            offset += compact ? size.width : size.height
            hasPlacedVisibleCard = true
        }
    }

    private func cardSizes(width: CGFloat, subviews: Subviews) -> [CGSize] {
        let distributionWidth = min(520, max(0, width - spacing) * 0.42)
        var sizes = subviews.enumerated().map { index, subview in
            let cardWidth = compact
                ? (index == 0 ? max(0, width - spacing - distributionWidth) : distributionWidth)
                : width
            let height = subview.sizeThatFits(ProposedViewSize(width: cardWidth, height: nil)).height
            return CGSize(width: cardWidth, height: height)
        }
        if compact, sizes.filter({ $0.height > 0 }).count == 1,
           let index = sizes.firstIndex(where: { $0.height > 0 }) {
            sizes[index] = CGSize(
                width: width,
                height: subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil)).height
            )
        }
        return sizes
    }
}
#endif

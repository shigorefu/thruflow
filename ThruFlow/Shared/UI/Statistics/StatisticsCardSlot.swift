#if os(macOS) || os(iOS)
import SwiftUI

extension EnvironmentValues {
    @Entry var statisticsFillsRow = false
}

struct StatisticsCardPresentationID: Equatable {
    struct Report: Equatable {
        let filter: StatisticsPeriodFilter
        let calendar: Calendar
        let dayBoundary: AppDayBoundary
    }

    let report: Report
    let isVisible: Bool
}

struct StatisticsCardSlot<Value, Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealedReport: StatisticsCardPresentationID.Report?

    let value: Value?
    let id: StatisticsCardPresentationID
    let placeholderHeight: CGFloat
    var showsLoading = true
    var fillsRow = false
    var animatesReveal = true
    @ViewBuilder let content: (Value) -> Content

    private struct RevealRequest: Equatable {
        let id: StatisticsCardPresentationID
        let isReady: Bool
        let skipsAnimation: Bool
    }

    var body: some View {
        let request = RevealRequest(
            id: id,
            isReady: value != nil,
            skipsAnimation: !animatesReveal || reduceMotion || Self.usesScreenshotAnchor
        )
        let isRevealed = request.isReady && (request.skipsAnimation || revealedReport == id.report)

        Group {
            if request.isReady || showsLoading {
                Group {
                #if os(iOS)
                // Keep Charts at their natural height instead of remeasuring them
                // on every frame of the Mac height-reveal animation.
                Group {
                    if let value {
                        content(value)
                            .environment(\.statisticsFillsRow, fillsRow)
                            .opacity(isRevealed ? 1 : 0)
                            .allowsHitTesting(isRevealed)
                            .accessibilityHidden(!isRevealed)
                    } else {
                        Color.clear
                            .frame(maxWidth: .infinity, minHeight: placeholderHeight)
                    }
                }
                #else
                StatisticsCardRevealLayout(
                    placeholderHeight: placeholderHeight,
                    progress: isRevealed ? 1 : 0,
                    fillsRow: fillsRow
                ) {
                    Group {
                        if let value {
                            content(value)
                                .environment(\.statisticsFillsRow, fillsRow)
                        } else {
                            Color.clear
                        }
                    }
                    .opacity(isRevealed ? 1 : 0)
                    .allowsHitTesting(isRevealed)
                    .accessibilityHidden(!isRevealed)
                }
                #endif
                }
                .clipped()
                .overlay {
                    if id.isVisible && !isRevealed {
                        FeatureLoadingIndicator()
                            .background(Color.secondary.opacity(0.055), in: RoundedRectangle(cornerRadius: 16))
                            .allowsHitTesting(false)
                            .transition(.opacity)
                    }
                }
            }
        }
        .task(id: request) {
            guard request.isReady else {
                revealedReport = nil
                return
            }
            guard id.isVisible, revealedReport != id.report else { return }
            if request.skipsAnimation {
                revealedReport = id.report
                return
            }
            await Task.yield()
            guard !Task.isCancelled else { return }
            #if os(iOS)
            let duration = 0.2
            #else
            let duration = 0.45
            #endif
            withAnimation(.easeInOut(duration: duration)) {
                revealedReport = id.report
            }
        }
    }

    private static var usesScreenshotAnchor: Bool {
        switch ScreenshotMode.initialScreen() {
        case .statisticsTrend, .statisticsBreakdown, .statisticsDots: true
        default: false
        }
    }
}

/// Animate the height a card occupies; paired cards can fill the height of their row.
private nonisolated struct StatisticsCardRevealLayout: Layout {
    let placeholderHeight: CGFloat
    var progress: CGFloat
    let fillsRow: Bool

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let card = subviews.first else { return .zero }
        let size = card.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        let height = (fillsRow ? proposal.height : nil)
            ?? placeholderHeight + (size.height - placeholderHeight) * progress
        return CGSize(width: proposal.width ?? size.width, height: max(0, height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(
            at: bounds.origin, anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width, height: fillsRow ? bounds.height : nil)
        )
    }
}
#endif

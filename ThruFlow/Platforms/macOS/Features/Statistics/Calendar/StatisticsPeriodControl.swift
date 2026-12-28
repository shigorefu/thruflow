#if os(macOS)
import AppKit
import SwiftUI

/// AppKit delivers an action even when the user presses the selected segment again.
struct StatisticsPeriodControl: NSViewRepresentable {
    let selectedPeriod: StatisticsPeriod?
    let selectPeriod: (StatisticsPeriod) -> Void
    let openCustomRange: () -> Void

    private var selectedIndex: Int {
        selectedPeriod.flatMap { StatisticsPeriod.allCases.firstIndex(of: $0) } ?? StatisticsPeriod.allCases.count
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(
            labels: StatisticsPeriod.allCases.map(\.displayName) + [String(localized: "期間を指定")],
            trackingMode: .selectOne,
            target: context.coordinator,
            action: #selector(Coordinator.activate(_:))
        )
        control.segmentDistribution = .fit
        control.borderShape = .capsule
        control.setAccessibilityLabel(String(localized: "統計期間"))
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.parent = self
        control.selectedSegment = selectedIndex
    }

    @MainActor
    final class Coordinator: NSObject {
        var parent: StatisticsPeriodControl

        init(_ parent: StatisticsPeriodControl) {
            self.parent = parent
        }

        @objc func activate(_ control: NSSegmentedControl) {
            let index = control.selectedSegment
            let periods = StatisticsPeriod.allCases
            if periods.indices.contains(index) {
                parent.selectPeriod(periods[index])
            } else if index == periods.count {
                // Opening the date editor doesn't apply its draft.
                control.selectedSegment = parent.selectedIndex
                parent.openCustomRange()
            }
        }
    }
}
#endif

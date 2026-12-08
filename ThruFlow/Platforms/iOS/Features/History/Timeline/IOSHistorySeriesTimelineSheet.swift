#if os(iOS)
import SwiftUI

struct IOSHistorySeriesTimelineSheet: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss

    let items: [HistoryCalendarItem]
    @State private var selectedItem: HistoryCalendarItem?
    @State private var coveredItems: [HistoryCalendarItem]?

    var body: some View {
        NavigationStack {
            IOSHistoryChronologicalTimeline(
                items: coveredItems ?? items,
                gapInterval: nil,
                onSelect: { item in
                    coveredItems = items.map { $0.presentationSnapshot() }
                    selectedItem = item
                }
            )
            .allowsHitTesting(coveredItems == nil)
            .iosCenteredNavigationTitle(String(localized: "一連の集中記録"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "閉じる")) {
                        dismiss()
                    }
                }
            }
        }
        .sheet(item: $selectedItem, onDismiss: {
            withAnimation(reduceMotion ? nil : .historyCalendarRecord) { coveredItems = nil }
        }) { item in
            IOSHistoryItemDetail(item: item)
                .presentationDetents(item.kind == .flow ? [.large] : [.medium])
        }
    }
}
#endif

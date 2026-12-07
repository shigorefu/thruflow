#if os(macOS)
import SwiftUI

/// Unsaved interval decoration; never participates in calendar selection or drag commands.
struct MacHistoryRecordDraftCard: View {
    let interval: DateInterval

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(String(localized: "新しい集中記録"))
                .font(.caption.weight(.semibold))
            Text("\(interval.start.formatted(date: .omitted, time: .shortened))–\(interval.end.formatted(date: .omitted, time: .shortened))")
                .font(.caption2.monospacedDigit())
        }
        .foregroundStyle(Color.accentColor)
        .padding(6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 5))
        .overlay {
            RoundedRectangle(cornerRadius: 5)
                .strokeBorder(Color.accentColor.opacity(0.65), style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }
}
#endif

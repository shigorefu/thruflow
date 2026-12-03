#if os(iOS)
import SwiftUI

struct IOSDashboardDistributionPage: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let snapshot: IOSFlowDashboardCards.Distribution
    @Binding var distributionMode: IOSDashboardDistributionMode

    var body: some View {
        let rows = snapshot.rows
        let scale = DashboardDistributionBarScale(focusSeconds: rows.map(\.focusSeconds))
        VStack(spacing: 12) {
            Picker(String(localized: "集計単位"), selection: $distributionMode) {
                ForEach(IOSDashboardDistributionMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            distributionDonut(rows: rows, snapshot: snapshot)
                .productContentFade(on: distributionMode)

            VStack(alignment: .leading, spacing: 9) {
                ForEach(rows.prefix(4)) { row in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("\(row.symbol) \(row.title)")
                                .font(.caption)
                                .lineLimit(1)
                            Spacer()
                            Text(focusText(row.focusSeconds))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        DashboardDistributionBar(
                            fraction: scale.fraction(for: row.focusSeconds),
                            color: Color(hex: row.colorHex)
                        )
                    }
                }
                if !rows.isEmpty {
                    DashboardDistributionScale(maximum: focusText(scale.maximumFocusSeconds))
                }
            }
            .productContentFade(on: distributionMode)

            if rows.isEmpty {
                Text(String(localized: "Flowを記録すると時間配分が表示されます"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private func distributionDonut(
        rows: [IOSDashboardDistributionRow],
        snapshot: IOSFlowDashboardCards.Distribution
    ) -> some View {
        ZStack {
            Circle()
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 12)
            ForEach(distributionSlices(rows: rows, snapshot: snapshot)) { slice in
                Circle()
                    .inset(by: 6)
                    .trim(from: slice.start, to: slice.end)
                    .stroke(
                        Color(hex: slice.colorHex),
                        style: StrokeStyle(lineWidth: 12, lineCap: .butt)
                    )
                    .rotationEffect(.degrees(-90))
            }
            VStack(spacing: 1) {
                Text(focusText(snapshot.totalFocusSeconds))
                    .font(.callout.weight(.bold))
                    .minimumScaleFactor(0.7)
                    .monospacedDigit()
                Text(String(localized: "今日の集中"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 112, height: 112)
        .frame(maxWidth: .infinity)
        .animation(reduceMotion ? nil : .smooth(duration: 0.24), value: snapshot.totalFocusSeconds)
    }

    private func distributionSlices(
        rows: [IOSDashboardDistributionRow],
        snapshot: IOSFlowDashboardCards.Distribution
    ) -> [IOSDashboardFlowSlice] {
        guard snapshot.totalFocusSeconds > 0 else { return [] }

        var cursor = 0.0
        return rows.map { row in
            let fraction = Double(row.focusSeconds) / Double(snapshot.totalFocusSeconds)
            let gap = rows.count > 1 ? min(0.004, fraction * 0.18) : 0
            let slice = IOSDashboardFlowSlice(
                id: row.id,
                start: cursor + (gap / 2),
                end: cursor + fraction - (gap / 2),
                colorHex: row.colorHex
            )
            cursor += fraction
            return slice
        }
    }

    private func focusText(_ seconds: Int) -> String {
        let minutes = seconds / 60
        if minutes >= 60 {
            return "\(minutes / 60):\(String(format: "%02d", minutes % 60))"
        }
        return "\(minutes)\(String(localized: "分"))"
    }
}

enum IOSDashboardDistributionMode: String, CaseIterable, Identifiable {
    case task
    case area

    var id: String { rawValue }
    var title: String { self == .task ? String(localized: "タスク別") : String(localized: "方向別") }
}

struct IOSDashboardDistributionRow: Identifiable, Equatable {
    let id: String
    let symbol: String
    let title: String
    let colorHex: String
    let focusSeconds: Int
}

private struct IOSDashboardFlowSlice: Identifiable {
    let id: String
    let start: Double
    let end: Double
    let colorHex: String
}
#endif

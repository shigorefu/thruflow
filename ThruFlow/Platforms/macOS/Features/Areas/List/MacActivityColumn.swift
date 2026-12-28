#if os(macOS) && THRUFLOW_LOCAL_BETA
import SwiftData
import SwiftUI

struct MacActivityColumn: View {
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var flow: ActiveFlowStore
    @Query(sort: \DayActivity.createdAt) private var activities: [DayActivity]
    @Query(filter: #Predicate<ActivityInterval> { $0.endedAt == nil }) private var running: [ActivityInterval]
    @State private var sheet: ActivitySheet?
    @State private var failed = false
    let areas: [Area]

    var body: some View {
        let current = running.first
        let displayedID = current?.id
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label(String(localized: "活動"), systemImage: "waveform.path.ecg")
                    .labelStyle(.titleAndIcon)
                    .font(.headline)
                Text(activities.count, format: .number)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.12), in: Capsule())
                Spacer()
                Button(String(localized: "活動の記録"), systemImage: "clock.arrow.circlepath") {
                    sheet = .history
                }
                .help(String(localized: "活動の記録"))
                Button(String(localized: "活動を追加"), systemImage: "plus") {
                    sheet = .create
                }
                .help(String(localized: "活動を追加"))
            }
            .buttonStyle(.borderless)
            .labelStyle(.iconOnly)
            .padding(.vertical, 4)

            if flow.timerState != nil {
                Text(String(localized: "フローを終了してから活動を開始してください。"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            VStack(spacing: 8) {
                ForEach(activities) { activity in
                    row(activity, active: current?.activityID == activity.id ? current : nil, displayedID: displayedID)
                }
            }
            .padding(.bottom, 8)
        }
        .task {
            do { try DayActivityService.seed(in: context) }
            catch { failed = true }
        }
        .sheet(item: $sheet) { ActivitySheetView(screen: $0) }
        .alert(String(localized: "活動を保存できませんでした。"), isPresented: $failed) {
            Button("OK") { failed = false }
        }
    }

    private func row(_ activity: DayActivity, active: ActivityInterval?, displayedID: UUID?) -> some View {
        let action = active == nil ? String(localized: "計測を開始") : String(localized: "計測を終了")
        return HStack(spacing: 12) {
            ActivityIcon(symbol: activity.symbol)
                .font(.title2)
                .frame(width: 36, height: 36)
                .background(.quaternary, in: .rect(cornerRadius: 8))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(activity.name).font(.headline)
                if let id = activity.areaID, let area = areas.first(where: { $0.id == id }) {
                    Text(area.name).font(.caption).foregroundStyle(.secondary)
                }
                if let active {
                    Text(active.startedAt, style: .timer)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Button {
                do {
                    try DayActivityService.performPanelAction(
                        active == nil ? activity : nil, displayedIntervalID: displayedID,
                        in: context, flowRunning: flow.timerState != nil
                    )
                } catch { failed = true }
            } label: {
                Image(systemName: active == nil ? "play.fill" : "stop.fill")
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .disabled(flow.timerState != nil)
            .help(action)
            .accessibilityLabel(action)
            .accessibilityValue(activity.name)
        }
        .padding(8)
        .background(Color.accentColor.opacity(active == nil ? 0.06 : 0.16), in: .rect(cornerRadius: 10))
    }
}
#endif

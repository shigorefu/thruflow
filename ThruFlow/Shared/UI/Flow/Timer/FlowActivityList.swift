#if os(macOS) || os(iOS)
import SwiftData
import SwiftUI

enum FlowContextPickerTab: String, CaseIterable, Identifiable {
    case tasks, habits, areas, activities

    // Activities has its own button, outside the segmented focus picker.
    static let focusTabs: [Self] = [.tasks, .habits, .areas]
    var id: String { rawValue }

    var title: String {
        switch self {
        case .tasks: String(localized: "タスク")
        case .habits: String(localized: "習慣一覧")
        case .areas: String(localized: "方向")
        case .activities: String(localized: "活動")
        }
    }
}

struct FlowActivityButton: View {
    @Binding var selection: FlowContextPickerTab

    var body: some View {
        let active = selection == .activities
        Group {
            if active {
                button.buttonStyle(.glassProminent)
            } else {
                button.buttonStyle(.glass)
            }
        }
        .buttonBorderShape(.capsule)
#if os(iOS)
        .font(.subheadline)
        .controlSize(.small)
#endif
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("timer.activities")
    }

    private var button: some View {
        Button {
            selection = .activities
        } label: {
            Text(FlowContextPickerTab.activities.title)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
    }
}

#if os(macOS)
extension EnvironmentValues {
    // The window owns the sheet so dismissing the picker cannot lose its draft.
    @Entry var timerActivitySheet: Binding<ActivitySheet?> = .constant(nil)
}
#endif

struct FlowActivityList: View {
    @EnvironmentObject private var flow: ActiveFlowStore
    @Query(sort: \DayActivity.createdAt) private var activities: [DayActivity]
    @Query(filter: #Predicate<ActivityInterval> { $0.endedAt == nil }) private var running: [ActivityInterval]
    @Binding var selection: TimerActivitySelection
    let onSelect: () -> Void
#if os(macOS)
    @Environment(\.timerActivitySheet) private var sheet
#else
    @State private var sheet: ActivitySheet?
    @State private var createdID: UUID?
#endif

    var body: some View {
#if os(macOS)
        actions
        choices
#else
        Section {
            actions
            choices
        }
        .sheet(item: $sheet, onDismiss: finishSheet) { screen in
            ActivitySheetView(screen: screen) { createdID = $0 }
        }
        .onChange(of: selection.id) { _, id in
            if id != nil && sheet == nil { onSelect() }
        }
#endif
    }

    private var actions: some View {
        HStack(spacing: 8) {
            Button { present(.create) } label: {
                Label(String(localized: "活動を追加"), systemImage: "plus.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
#if os(macOS)
                    .padding(.horizontal, 12)
                    .background(.tint.opacity(0.08), in: .rect(cornerRadius: 8))
#endif
                    .contentShape(Rectangle())
            }
            Button { present(.history) } label: {
                Label(String(localized: "活動の記録"), systemImage: "clock.arrow.circlepath")
                    .labelStyle(.iconOnly)
                    .frame(minWidth: 42, minHeight: 42)
                    .contentShape(Rectangle())
            }
            .help(String(localized: "活動の記録"))
        }
        .foregroundStyle(.tint)
        .buttonStyle(.plain)
    }

    @ViewBuilder private var choices: some View {
        if flow.timerState != nil {
            Text(String(localized: "フローを終了してから活動を開始してください。"))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        ForEach(activities) { activity in
            Button {
                guard selection.select(activity.id, activities: activities, running: running.first,
                                       flowRunning: flow.timerState != nil) else { return }
#if os(macOS)
                onSelect()
#endif
            } label: {
                HStack(spacing: 12) {
                    ActivityIcon(symbol: activity.symbol)
                        .font(.title2)
                        .foregroundStyle(.tint)
                        .frame(width: 38, height: 38)
                        .background(.tint.opacity(0.09), in: .rect(cornerRadius: 10))
                        .accessibilityHidden(true)
                    Text(verbatim: activity.name)
                        .multilineTextAlignment(.leading)
#if os(macOS)
                        .font(.body.weight(.semibold))
#endif
                    Spacer(minLength: 0)
                }
#if os(macOS)
                .padding(10)
                .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 14))
#endif
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(flow.timerState != nil || !running.isEmpty)
            .accessibilityIdentifier("timer.activity.choice.\(activity.id)")
        }
    }

    private func present(_ destination: ActivitySheet) {
#if os(macOS)
        onSelect()
        sheet.wrappedValue = destination
#else
        sheet = destination
#endif
    }

#if os(iOS)
    private func finishSheet() {
        defer { createdID = nil }
        if selection.id != nil {
            onSelect()
        } else if let createdID, running.isEmpty, flow.timerState == nil {
            selection.id = createdID
        }
    }
#endif
}
#endif

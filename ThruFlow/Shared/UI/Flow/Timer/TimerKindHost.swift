#if THRUFLOW_LOCAL_BETA
import SwiftData
import SwiftUI

#if os(macOS) || os(iOS)
/// The main app and the Mac menu-bar player use the same selection and timer.
struct TimerKindHost<Focus: View>: View {
    private enum Destination: Int, Identifiable {
        case create, history
        var id: Int { rawValue }
    }

    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var flow: ActiveFlowStore
    @Query(sort: \DayActivity.createdAt) private var activities: [DayActivity]
    @Query(filter: #Predicate<ActivityInterval> { $0.endedAt == nil }) private var running: [ActivityInterval]
    @State private var selection = TimerActivitySelection()
    @State private var destination: Destination?
    @State private var failed = false
    let style: FlowTimerPanelStyle
    @ViewBuilder let focus: () -> Focus

    private var canSelect: Bool { flow.timerState == nil && running.isEmpty }

    var body: some View {
        let id = selection.resolvedID(activities: activities, running: running.first,
                                      flowRunning: flow.timerState != nil)
        let selected = activities.first { $0.id == id }
        VStack(spacing: 10) {
            kindMenu(selected)
            if let selected {
                ActivityTimerFace(activity: selected, interval: running.first)
                    .frame(maxWidth: .infinity, minHeight: style == .mobile ? 228 : 288)
                    .transition(reduceMotion ? .identity : .opacity)
            } else {
                focus()
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: id)
        .onChange(of: running.first?.activityID, initial: true) { _, active in
            if let active { selection.id = active }
        }
        .onChange(of: flow.timerState != nil) { _, started in
            if started { selection.id = nil }
        }
        .task {
            do { try DayActivityService.seed(in: context) } catch { failed = true }
        }
        .alert(String(localized: "活動を保存できませんでした。"), isPresented: $failed) {
            Button("OK") { failed = false }
        }
        .sheet(item: $destination) { screen in
            NavigationStack {
                Group {
                    switch screen {
                    case .create:
                        Form {
                            ActivityCreationSection { id in
                                if canSelect { selection.id = id }
                                destination = nil
                            }
                        }
                        .formStyle(.grouped)
                        .navigationTitle(String(localized: "活動を追加"))
                    case .history:
                        DayActivityHistory()
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(String(localized: "閉じる")) { destination = nil }
                    }
                }
            }
            #if os(macOS)
            .frame(minWidth: 400, minHeight: 360)
            #endif
        }
    }

    private func kindMenu(_ selected: DayActivity?) -> some View {
        let title = selected?.name ?? String(localized: "Flowタイマー")
        return Menu {
            Picker(String(localized: "タイマーの種類"), selection: Binding<UUID?>(
                get: { selected?.id },
                set: { if canSelect { selection.id = $0 } }
            )) {
                Label(String(localized: "Flowタイマー"), systemImage: "timer").tag(UUID?.none)
                ForEach(activities) { activity in
                    Label(activity.name, systemImage: activity.symbol).tag(Optional(activity.id))
                }
            }
            .pickerStyle(.inline)
            .disabled(!canSelect)
            Divider()
            Button(String(localized: "活動を追加"), systemImage: "plus") { destination = .create }
            Button(String(localized: "活動の記録"), systemImage: "clock.arrow.circlepath") { destination = .history }
        } label: {
            Label(title, systemImage: selected?.symbol ?? "timer")
                .lineLimit(1)
                .labelStyle(.titleAndIcon)
                .font(.headline)
        }
        .menuIndicator(.visible)
        .accessibilityLabel(String(localized: "タイマーの種類"))
        .accessibilityValue(title)
        .accessibilityIdentifier("timer.kind")
    }
}
#endif

struct ActivityTimerFace: View {
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var flow: ActiveFlowStore
    let activity: DayActivity
    let interval: ActivityInterval?
    @State private var failed = false

    var body: some View {
        let start = interval?.startedAt
        let expected = interval?.id
        VStack(spacing: 12) {
            #if !os(watchOS)
            Image(systemName: activity.symbol)
                .font(.system(size: 42, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.tint)
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .accessibilityHidden(true)
            #endif

            Group {
                if let start {
                    Text(start, style: .timer)
                } else {
                    Text(Duration.zero, format: .time(pattern: .minuteSecond))
                }
            }
            .font(.system(.largeTitle, design: .rounded, weight: .semibold))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.55)
            .multilineTextAlignment(.center)

            Button {
                do {
                    try DayActivityService.performTimerAction(activity, displayedIntervalID: expected,
                        in: context, flowRunning: flow.timerState != nil)
                } catch { failed = true }
            } label: {
                Label(start == nil ? String(localized: "計測を開始") : String(localized: "計測を終了"),
                      systemImage: start == nil ? "play.fill" : "stop.fill")
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
            }
            .buttonStyle(.glassProminent)
            .tint(start == nil ? Color.accentColor : .red)
            #if !os(watchOS)
            .controlSize(.large)
            #endif
            .accessibilityIdentifier("timer.activity.action")
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: expected)
        .alert(String(localized: "活動を保存できませんでした。"), isPresented: $failed) {
            Button("OK") { failed = false }
        }
    }
}
#endif

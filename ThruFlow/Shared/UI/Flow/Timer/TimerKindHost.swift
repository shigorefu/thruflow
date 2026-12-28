#if THRUFLOW_LOCAL_BETA
import SwiftData
import SwiftUI

#if os(macOS) || os(iOS)
enum ActivitySheet: Int, Identifiable {
    case create, history
    var id: Int { rawValue }
}

struct ActivitySheetView: View {
    @Environment(\.dismiss) private var dismiss
    let screen: ActivitySheet
    var onCreate: (UUID) -> Void = { _ in }

    var body: some View {
        NavigationStack {
            Group {
                switch screen {
                case .create:
                    Form {
                        ActivityCreationSection { id in
                            onCreate(id)
                            dismiss()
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
                    Button(String(localized: "閉じる")) { dismiss() }
                }
            }
        }
#if os(macOS)
        .frame(minWidth: 400, minHeight: 360)
#endif
    }
}

/// The main app and the Mac menu-bar player use the same selection and timer.
struct TimerKindHost<Focus: View>: View {
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var flow: ActiveFlowStore
    @Query(sort: \DayActivity.createdAt) private var activities: [DayActivity]
    @Query(filter: #Predicate<ActivityInterval> { $0.endedAt == nil }) private var running: [ActivityInterval]
    @Binding var selection: TimerActivitySelection
#if os(macOS)
    @State private var destination: ActivitySheet?
#endif
    @State private var failed = false
    let style: FlowTimerPanelStyle
    @ViewBuilder let focus: () -> Focus

    var body: some View {
        let id = selection.resolvedID(activities: activities, running: running.first,
                                      flowRunning: flow.timerState != nil)
        let selected = activities.first { $0.id == id }
        VStack(spacing: 10) {
            if let selected {
                HStack {
                    Button {
                        selection.select(nil, activities: activities, running: running.first,
                                         flowRunning: flow.timerState != nil)
                    } label: {
                        Image(systemName: "chevron.backward")
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .accessibilityLabel(String(localized: "戻る"))
                    .accessibilityIdentifier("timer.activity.back")
                    .disabled(!running.isEmpty)
                    .opacity(running.isEmpty ? 1 : 0)
                    .accessibilityHidden(!running.isEmpty)

                    Spacer(minLength: 0)
                }
                .overlay {
                    Text(verbatim: selected.name)
                        .font(.headline)
                        .lineLimit(1)
                        .padding(.horizontal, 48)
                }
                ActivityTimerFace(activity: selected, interval: running.first)
                    .frame(maxWidth: .infinity, minHeight: style == .mobile ? 228 : 288)
                    .transition(reduceMotion ? .identity : .opacity)
            } else {
                focus()
#if os(macOS)
                    .environment(\.timerActivitySheet, $destination)
#endif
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
#if os(macOS)
        .sheet(item: $destination) { screen in
            ActivitySheetView(screen: screen) { id in
                if running.isEmpty, flow.timerState == nil { selection.id = id }
            }
        }
#endif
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
            ActivityIcon(symbol: activity.symbol)
                .font(.system(size: 42, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.tint)
                .shadow(color: Color.accentColor.opacity(0.34), radius: 8)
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
                    #if !os(watchOS)
                    .symbolEffect(.bounce, options: .speed(1.6), value: reduceMotion ? nil : expected)
                    #endif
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

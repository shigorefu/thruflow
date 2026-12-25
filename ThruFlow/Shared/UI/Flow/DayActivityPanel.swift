import SwiftData
import SwiftUI

#if THRUFLOW_LOCAL_BETA
struct DayActivityButton: View {
    @State private var presented = false
    @Query(filter: #Predicate<ActivityInterval> { $0.endedAt == nil }) private var active: [ActivityInterval]

    var body: some View {
        Button {
            presented = true
        } label: {
            if let current = active.first {
                Label {
                    Text(current.startedAt, style: .timer).monospacedDigit().fixedSize()
                } icon: { Image(systemName: current.symbol) }
                .labelStyle(.titleAndIcon)
            } else {
                Label(String(localized: "活動"), systemImage: "waveform.path.ecg")
            }
        }
        .sheet(isPresented: $presented) {
            NavigationStack {
                DayActivityPanel()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(String(localized: "完了")) { presented = false }
                        }
                    }
            }
            #if os(macOS)
            .frame(minWidth: 420, idealWidth: 480, minHeight: 480, idealHeight: 580)
            #endif
        }
    }
}

struct DayActivityPanel: View {
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduced
    @EnvironmentObject private var flow: ActiveFlowStore
    @Query(sort: \Area.sortIndex) private var areas: [Area]
    @Query(sort: \DayActivity.createdAt) private var activities: [DayActivity]
    @Query(filter: #Predicate<ActivityInterval> { $0.endedAt == nil }) private var running: [ActivityInterval]
    @State private var error = false

    var body: some View {
        List {
            if let active = running.first {
                Section {
                    VStack(spacing: 12) {
                        Label(active.name, systemImage: active.symbol).font(.headline)
                        Text(active.startedAt, style: .timer)
                            .font(.system(.largeTitle, design: .rounded, weight: .medium))
                            .monospacedDigit()
                        Button(String(localized: "計測を終了"), systemImage: "stop.fill") { change(nil) }
                            .buttonStyle(.glassProminent).tint(.red)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical)
                    .accessibilityElement(children: .contain)
                    .id(active.id)
                    .transition(reduced ? .opacity : .push(from: .trailing))
                }
            }
            Section {
                if flow.timerState != nil {
                    Text(String(localized: "フローを終了してから活動を開始してください。")).font(.callout)
                }
                ForEach(activities) { activity in
                    Button { change(activity) } label: {
                        HStack {
                            Label(activity.name, systemImage: activity.symbol)
                            Spacer()
                            if let areaID = activity.areaID, let area = areas.first(where: { $0.id == areaID }) {
                                Text(area.name).font(.caption).foregroundStyle(.secondary)
                            }
                            Image(systemName: running.first?.activityID == activity.id ? "waveform" : "play.fill")
                                .contentTransition(.symbolEffect(.replace))
                        }
                    }
                    .accessibilityHint(String(localized: "計測を開始します。"))
                    .disabled(flow.timerState != nil || running.first?.activityID == activity.id)
                }
            }
            ActivityCreationSection { _ in }
            NavigationLink { DayActivityHistory() } label: {
                Label(String(localized: "活動の記録"), systemImage: "clock.arrow.circlepath")
            }
            #if os(watchOS)
            TimerFeedbackToggle()
            #endif
        }
        .animation(reduced ? nil : .smooth, value: running.first?.id)
        .navigationTitle(String(localized: "活動"))
        .task {
            do { try DayActivityService.seed(in: context) } catch { self.error = true }
        }
        .alert(String(localized: "活動を保存できませんでした。"), isPresented: $error) {
            Button("OK") { error = false }
        }
    }

    private func change(_ activity: DayActivity?) {
        do {
            try DayActivityService.switchTo(activity, in: context, flowRunning: flow.timerState != nil)
        } catch { self.error = true }
    }
}

struct ActivityCreationSection: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Area.sortIndex) private var areas: [Area]
    @State private var name = ""
    @State private var symbol = "sparkles"
    @State private var areaID: UUID?
    @State private var error = false
    let onCreate: (UUID) -> Void

    var body: some View {
        Section(String(localized: "活動を追加")) {
            TextField(String(localized: "活動名"), text: $name)
            Picker(String(localized: "分野"), selection: $areaID) {
                Text(String(localized: "なし")).tag(UUID?.none)
                ForEach(areas.filter { !$0.isArchived && !DefaultAreas.isTaskInbox($0) }) { area in
                    Text(area.name).tag(Optional(area.id))
                }
            }
            Picker(String(localized: "アイコン"), selection: $symbol) {
                ForEach(["sparkles", "book.fill", "figure.run", "gamecontroller.fill", "bed.double.fill",
                         "cup.and.saucer.fill", "music.note", "bicycle"], id: \.self) {
                    Image(systemName: $0).tag($0)
                }
            }
            Button(String(localized: "活動を追加"), systemImage: "plus") {
                do {
                    let id = try DayActivityService.create(name: name, symbol: symbol, areaID: areaID, in: context)
                    name = ""
                    onCreate(id)
                } catch { self.error = true }
            }
            .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .alert(String(localized: "活動を保存できませんでした。"), isPresented: $error) {
            Button("OK") { error = false }
        }
    }
}

struct DayActivityHistory: View {
    @Query(filter: #Predicate<ActivityInterval> { $0.endedAt != nil },
           sort: \ActivityInterval.startedAt, order: .reverse) private var entries: [ActivityInterval]

    var body: some View {
        List(entries) { entry in
            VStack(alignment: .leading) {
                Label(entry.name, systemImage: entry.symbol).font(.headline)
                Text(entry.startedAt, format: .dateTime.year().month().day().hour().minute()).font(.caption)
                if let end = entry.endedAt {
                    Text(Duration.seconds(end.timeIntervalSince(entry.startedAt)).formatted(.time(pattern: .hourMinuteSecond)))
                        .monospacedDigit()
                }
            }
        }
        .navigationTitle(String(localized: "活動の記録"))
    }
}

struct TimerFeedbackToggle: View {
    @AppStorage(TimerFeedback.key) private var sound = true
    var body: some View {
        #if os(watchOS)
        Toggle(String(localized: "音と振動"), isOn: $sound)
        #else
        Toggle(String(localized: "タイマーのサウンド"), isOn: $sound)
        #endif
    }
}
#endif

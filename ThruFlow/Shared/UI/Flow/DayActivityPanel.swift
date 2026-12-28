import SwiftData
import SwiftUI

// Activities can carry either a user-selected emoji or an existing SF Symbol.
// Use text in native menus so an emoji survives conversion into a menu item.
struct ActivityLabel: View {
    let name: String
    let symbol: String

    var body: some View {
        if let emoji = ActivityIcon.emoji(for: symbol) {
            Text(verbatim: "\(emoji)  \(name)")
                .accessibilityLabel(name)
        } else {
            Label(name, systemImage: symbol)
        }
    }
}

struct ActivityIcon: View {
    let symbol: String

    static func emoji(for symbol: String) -> String? {
#if os(macOS)
        switch symbol {
        case "bed.double.fill": return "😴"
        case "fork.knife": return "🍽️"
        case "gamecontroller.fill": return "🎮"
        case "book.fill": return "📚"
        case "figure.run": return "🏃"
        case "figure.walk": return "🚶"
        case "cup.and.saucer.fill": return "☕️"
        case "music.note": return "🎵"
        case "bicycle": return "🚲"
        case "sparkles": return "✨"
        default: break
        }
#endif
        return EmojiValidation.normalizedSingleEmoji(from: symbol)
    }

    var body: some View {
        if let emoji = Self.emoji(for: symbol) {
            Text(verbatim: emoji)
        } else {
            Image(systemName: symbol)
        }
    }
}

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
                } icon: { ActivityIcon(symbol: current.symbol) }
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
        let displayedID = running.first?.id
        List {
            if let active = running.first {
                Section {
                    VStack(spacing: 12) {
                        ActivityLabel(name: active.name, symbol: active.symbol).font(.headline)
                        Text(active.startedAt, style: .timer)
                            .font(.system(.largeTitle, design: .rounded, weight: .medium))
                            .monospacedDigit()
                        Button(String(localized: "計測を終了"), systemImage: "stop.fill") {
                            change(nil, displayedID: displayedID)
                        }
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
                    Button { change(activity, displayedID: displayedID) } label: {
                        HStack {
                            ActivityLabel(name: activity.name, symbol: activity.symbol)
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

    private func change(_ activity: DayActivity?, displayedID: UUID?) {
        do {
            try DayActivityService.performPanelAction(
                activity, displayedIntervalID: displayedID, in: context, flowRunning: flow.timerState != nil
            )
        } catch { self.error = true }
    }
}

struct ActivityCreationSection: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Area.sortIndex) private var areas: [Area]
    @State private var name = ""
#if os(macOS)
    @State private var symbol = "✨"
    @State private var showsEmojiPicker = false
#else
    @State private var symbol = "sparkles"
#endif
    @State private var areaID: UUID?
    @State private var error = false
    let onCreate: (UUID) -> Void

    var body: some View {
        Section(String(localized: "活動を追加")) {
#if os(macOS)
            HStack(spacing: 14) {
                Button { showsEmojiPicker = true } label: {
                    Text(verbatim: symbol)
                        .font(.largeTitle)
                        .frame(width: 48, height: 48)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .accessibilityLabel(String(localized: "絵文字を選択"))
                .accessibilityValue(symbol)
                .popover(isPresented: $showsEmojiPicker) {
                    EmojiPickerView(selection: $symbol)
                        .frame(width: 500, height: 480)
                }
                TextField(String(localized: "活動名"), text: $name)
                    .textFieldStyle(.plain)
                    .font(.title3)
            }
#else
            TextField(String(localized: "活動名"), text: $name)
#endif
            Picker(String(localized: "分野"), selection: $areaID) {
                Text(String(localized: "なし")).tag(UUID?.none)
                ForEach(areas.filter { !$0.isArchived && !DefaultAreas.isTaskInbox($0) }) { area in
                    Text(area.name).tag(Optional(area.id))
                }
            }
#if !os(macOS)
            Picker(String(localized: "アイコン"), selection: $symbol) {
                ForEach(["sparkles", "book.fill", "figure.run", "gamecontroller.fill", "bed.double.fill",
                         "cup.and.saucer.fill", "music.note", "bicycle"], id: \.self) {
                    Image(systemName: $0).tag($0)
                }
            }
#endif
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
                ActivityLabel(name: entry.name, symbol: entry.symbol).font(.headline)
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

#if os(watchOS)
import Foundation
import SwiftData
import SwiftUI

struct WatchTimerView: View {
    @Environment(\.appDayBoundary) private var dayBoundary
    @Environment(\.calendar) private var calendar
    @EnvironmentObject private var activeFlowStore: ActiveFlowStore

    @Query(sort: \Area.sortIndex) private var areas: [Area]
    @Query private var todos: [Todo]

    #if THRUFLOW_LOCAL_BETA
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \DayActivity.createdAt) private var activities: [DayActivity]
    @Query(filter: #Predicate<ActivityInterval> { $0.endedAt == nil }) private var running: [ActivityInterval]
    @State private var activitySelection = TimerActivitySelection()
    @State private var seedFailed = false
    #endif

    let isVisible: Bool
    @State private var wallClockRevision = Date.now
    @State private var showsMemo = false
    @State private var presentedTaskSwitchID: UUID?
    @State private var isContextPickerVisible = false

    var body: some View {
        GeometryReader { proxy in
            let isCompact = proxy.size.width < 196

            VStack(spacing: 4) {
                modePicker(isCompact: isCompact)
                #if THRUFLOW_LOCAL_BETA
                if let selectedActivity {
                    ActivityTimerFace(activity: selectedActivity, interval: running.first)
                } else {
                    focusControls(isCompact: isCompact)
                }
                #else
                focusControls(isCompact: isCompact)
                #endif
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 4)
        }
        #if THRUFLOW_LOCAL_BETA
        .task(id: isVisible) {
            guard isVisible, !Task.isCancelled, activities.isEmpty else { return }
            do { try DayActivityService.seed(in: modelContext) }
            catch { seedFailed = true }
        }
        .onChange(of: running.first?.activityID, initial: true) { _, id in
            if let id { activitySelection.id = id }
        }
        .onChange(of: activeFlowStore.timerState != nil) { _, started in
            if started { activitySelection.id = nil }
        }
        .alert(String(localized: "活動を保存できませんでした。"), isPresented: $seedFailed) {
            Button("OK") { seedFailed = false }
        }
        #endif
        .onChange(of: isVisible) { _, visible in
            if visible { wallClockRevision = .now }
        }
        .sheet(isPresented: $showsMemo, onDismiss: { presentedTaskSwitchID = nil }) {
            WatchFlowMemoView(todo: activeFlowStore.memoTodo, taskSwitchID: presentedTaskSwitchID) {
                showsMemo = false
            }
            .interactiveDismissDisabled(presentedTaskSwitchID != nil)
        }
        .onChange(of: activeFlowStore.pendingTaskSwitch?.id) { _, _ in
            presentTaskSwitchMemoIfNeeded()
        }
    }

    @ViewBuilder
    private func focusControls(isCompact: Bool) -> some View {
        contextPicker
        HStack(spacing: isCompact ? 3 : 6) {
            // Keep the controls at their intended size and fit the ring in the remaining space.
            GeometryReader { space in
                let diameter = min(space.size.width, space.size.height, isCompact ? 66 : 92)
                FlowPlayerTimeline(.display(for: activeFlowStore.timerState, active: isVisible)) { timeline in
                    WatchTimerRing(now: isVisible ? timeline.date : wallClockRevision,
                                   size: diameter, tint: primaryTint)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            WatchTimerControls(
                isCompact: isCompact,
                selectedArea: selectedArea,
                selectedTodo: selectedTodo,
                primaryTint: primaryTint,
                showsMemo: $showsMemo
            )
            .fixedSize(horizontal: true, vertical: false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var contextPicker: some View {
        NavigationLink {
            WatchFlowContextPicker()
                .onAppear { isContextPickerVisible = true }
                .onDisappear {
                    isContextPickerVisible = false
                    presentTaskSwitchMemoIfNeeded()
                }
        } label: {
            HStack(spacing: 6) {
                Text(selectedArea?.symbolName ?? "🎯")
                VStack(alignment: .leading, spacing: 0) {
                    Text(selectedContextTitle)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Text(selectedArea == nil ? String(localized: "分野") : TodoDisplay.flowContextName(for: selectedTodo, area: selectedArea))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.glass)
        .controlSize(.small)
        .tint(tint)
    }

    private func presentTaskSwitchMemoIfNeeded() {
        guard !isContextPickerVisible else { return }
        if showsMemo, let requestID = presentedTaskSwitchID {
            if activeFlowStore.pendingTaskSwitch?.id != requestID { showsMemo = false }
            return
        }
        guard !showsMemo, let requestID = activeFlowStore.pendingTaskSwitch?.id else { return }
        presentedTaskSwitchID = requestID
        showsMemo = true
    }

    private var selectedActivity: DayActivity? {
        #if THRUFLOW_LOCAL_BETA
        let id = activitySelection.resolvedID(
            activities: activities, running: running.first, flowRunning: activeFlowStore.timerState != nil
        )
        return activities.first { $0.id == id }
        #else
        return nil
        #endif
    }

    private func modePicker(isCompact: Bool) -> some View {
        NavigationLink {
            #if THRUFLOW_LOCAL_BETA
            WatchFlowModePicker(activitySelection: $activitySelection)
            #else
            WatchFlowModePicker()
            #endif
        } label: {
            HStack {
                if let selectedActivity {
                    ActivityLabel(name: selectedActivity.name, symbol: selectedActivity.symbol)
                } else {
                    Text(activeFlowStore.selectedMode.displayName)
                    if !isCompact {
                        Spacer(minLength: 0)
                        Text(activeFlowStore.selectedMode.compactDurationText)
                            .foregroundStyle(.secondary)
                    }
                }
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .font(.caption.weight(.semibold))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.glass)
        .controlSize(.small)
        #if THRUFLOW_LOCAL_BETA
        .disabled(!running.isEmpty)
        .accessibilityLabel(String(localized: "タイマーの種類"))
        .accessibilityValue(selectedActivity?.name ?? activeFlowStore.selectedMode.displayName)
        .accessibilityIdentifier("timer.kind")
        #endif
    }

    private var activeAreas: [Area] {
        areas.filter { $0.archivedAt == nil }
    }

    private var todayTodos: [Todo] {
        FlowDashboardTodoSorter().sorted(
            todos.filter {
                TodayTodoFilter(
                    calendar: calendar,
                    dayBoundary: dayBoundary
                ).includes($0)
            }
        )
    }

    private var selectedArea: Area? {
        activeAreas.first { $0.id == activeFlowStore.selectedAreaID }
    }

    private var selectedTodo: Todo? {
        todayTodos.first { $0.id == activeFlowStore.selectedTodoID }
    }

    private var selectedContextTitle: String {
        if let selectedTodo {
            return TodoDisplay.flowTitle(for: selectedTodo)
        }
        return selectedArea?.name ?? String(localized: "タスクを選択")
    }

    private var tint: Color {
        activeFlowStore.isBreakPhase
            ? .secondary
            : Color(hex: selectedArea?.colorHex ?? "#0A84FF")
    }

    private var primaryTint: Color {
        switch FlowTimerPrimaryTintRole(
            phase: activeFlowStore.phase,
            isFocusOvertime: false
        ) {
        case .area:
            Color(hex: selectedArea?.colorHex ?? "#0A84FF")
        case .paused, .breakTime:
            .secondary
        }
    }
}
#endif

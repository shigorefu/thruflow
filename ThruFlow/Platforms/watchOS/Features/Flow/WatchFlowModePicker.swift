#if os(watchOS)
import Foundation
import SwiftData
import SwiftUI

struct WatchFlowModePicker: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var activeFlowStore: ActiveFlowStore

    #if THRUFLOW_LOCAL_BETA
    @Binding var activitySelection: TimerActivitySelection
    @Query(sort: \DayActivity.createdAt) private var activities: [DayActivity]
    @Query(filter: #Predicate<ActivityInterval> { $0.endedAt == nil }) private var running: [ActivityInterval]
    private let title = String(localized: "タイマーの種類")
    #else
    private let title = String(localized: "Flowタイプ")
    #endif

    private enum Choice: Hashable {
        case flow(FlowMode)
        #if THRUFLOW_LOCAL_BETA
        case activity(UUID)
        #endif
    }

    private let modes: [FlowMode] = [.sprint, .twentyFiveFive, .fiftyTen]

    var body: some View {
        List {
            Picker(title, selection: Binding(get: { selectedChoice }, set: select)) {
                ForEach(modes) { mode in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(mode.displayName)
                        Text(mode.blockSummary)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .tag(Choice.flow(mode))
                }
                if activeFlowStore.selectedMode == .adaptive {
                    Text(FlowMode.adaptive.displayName).tag(Choice.flow(.adaptive)).disabled(true)
                }
                #if THRUFLOW_LOCAL_BETA
                ForEach(activities) { activity in
                    ActivityLabel(name: activity.name, symbol: activity.symbol)
                        .tag(Choice.activity(activity.id))
                        .disabled(activeFlowStore.timerState != nil)
                }
                #endif
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
        .navigationTitle(title)
        #if THRUFLOW_LOCAL_BETA
        .onChange(of: running.first?.id, initial: true) { _, id in
            if id != nil { dismiss() }
        }
        #endif
    }

    private var selectedChoice: Choice {
        #if THRUFLOW_LOCAL_BETA
        if let id = activitySelection.resolvedID(
            activities: activities, running: running.first, flowRunning: activeFlowStore.timerState != nil
        ) {
            return .activity(id)
        }
        #endif
        return .flow(activeFlowStore.selectedMode)
    }

    private func select(_ choice: Choice) {
        #if THRUFLOW_LOCAL_BETA
        guard running.isEmpty else { return }
        #endif
        switch choice {
        case .flow(let mode):
            #if THRUFLOW_LOCAL_BETA
            activitySelection.id = nil
            #endif
            activeFlowStore.selectMode(mode, modelContext: modelContext)
        #if THRUFLOW_LOCAL_BETA
        case .activity(let id):
            guard activeFlowStore.timerState == nil, activities.contains(where: { $0.id == id }) else { return }
            activitySelection.id = id
        #endif
        }
        dismiss()
    }
}
#endif

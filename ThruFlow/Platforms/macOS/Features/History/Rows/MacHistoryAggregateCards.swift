#if os(macOS)
import SwiftUI

struct MacHistoryPeriodSummary: View {
    let snapshot: DayHistorySnapshot

    var body: some View {
        let focusSeconds = snapshot.totalFocusSeconds
        return LazyVGrid(columns: [
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10)
        ], spacing: 10) {
            HistorySummaryTile(
                title: String(localized: "集中"),
                value: durationText(focusSeconds),
                systemImage: "timer"
            )
            HistorySummaryTile(
                title: String(localized: "ブロック"),
                value: BlockUnit.displayText(forFocusedSeconds: focusSeconds),
                systemImage: "square.stack.3d.up"
            )
            HistorySummaryTile(
                title: String(localized: "集中回数"),
                value: "\(snapshot.flowCount)",
                systemImage: "waveform.path.ecg"
            )
        }
    }

    private func durationText(_ seconds: Int) -> String {
        let minutes = max(0, seconds) / 60
        if minutes < 60 { return String(localized: "\(minutes)分") }
        return String(localized: "\(minutes / 60)時間\(minutes % 60)分")
    }
}

struct MacHistoryTaskBreakdown: View {
    @Environment(\.calendar) private var calendar
    @Environment(\.locale) private var locale
    let snapshot: DayHistorySnapshot
    let weeklySections: [HistoryTaskDaySection]
    let visibleTypes: Set<AreaType>
    let isDay: Bool
    @Binding var expandedIDs: Set<String>
    let onToggleCheckbox: (DayHistoryTaskSummary) -> Void
    let onEdit: (Todo) -> Void
    let onEditFlow: (DayHistoryFlow) -> Void
    let onAddFlow: (Todo) -> Void

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            Text(String(localized: "タスク別"))
                .font(.headline)

            if !weeklySections.isEmpty {
                ForEach(weeklySections) { section in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(taskSectionTitle(section.date))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(calendar.isDateInToday(section.date) ? Color.accentColor : Color.secondary)
                            .padding(.top, 6)

                        taskRows(
                            section.tasks,
                            snapshot: section.snapshot,
                            expansionPrefix: section.id,
                            allowsGroupedCheckboxToggle: true
                        )
                    }
                }
            } else {
                let tasks = snapshot.taskSummaries.filter { visibleTypes.contains($0.areaType) }
                if tasks.isEmpty {
                    MacHistoryEmptyState()
                } else {
                    taskRows(
                        tasks,
                        snapshot: snapshot,
                        expansionPrefix: "range",
                        allowsGroupedCheckboxToggle: isDay
                    )
                }
            }
        }
    }

    private func taskRows(
        _ tasks: [DayHistoryTaskSummary],
        snapshot: DayHistorySnapshot,
        expansionPrefix: String,
        allowsGroupedCheckboxToggle: Bool
    ) -> some View {
        ForEach(tasks) { task in
            let expansionID = "\(expansionPrefix)-\(task.id)"
            HistoryExpandableTaskRow(
                task: task,
                flows: flows(for: task, in: snapshot),
                isExpanded: expandedIDs.contains(expansionID),
                onToggleExpansion: { toggleTaskExpansion(expansionID) },
                onToggleCheckbox: task.todos.count == 1 || allowsGroupedCheckboxToggle
                    ? { onToggleCheckbox(task) }
                    : nil,
                onEdit: onEdit,
                onEditFlow: onEditFlow,
                onAddFlow: onAddFlow
            )
        }
    }

    private func flows(for task: DayHistoryTaskSummary, in snapshot: DayHistorySnapshot) -> [DayHistoryFlow] {
        return snapshot.flows.filter { flow in
            if let todoID = flow.todoID, !task.linkedTodoIDs.isEmpty {
                return task.linkedTodoIDs.contains(todoID)
            }
            return flow.todoID == nil && flow.areaID == task.areaID
        }
    }

    private func toggleTaskExpansion(_ id: String) {
        withAnimation(.snappy(duration: 0.2)) {
            if expandedIDs.remove(id) == nil { expandedIDs.insert(id) }
        }
    }

    private func taskSectionTitle(_ date: Date) -> String {
        date.formatted(.dateTime.locale(locale).month().day().weekday(.wide))
    }
}

struct MacHistoryAreaBreakdown: View {
    let snapshot: DayHistorySnapshot
    let visibleTypes: Set<AreaType>
    @Binding var expandedIDs: Set<UUID>
    let onToggleCheckbox: (DayHistoryTaskSummary) -> Void
    let onEdit: (Todo) -> Void
    let onEditFlow: (DayHistoryFlow) -> Void
    let onAddTask: (UUID) -> Void

    var body: some View {
        let areas = snapshot.areaSummaries.filter { visibleTypes.contains($0.areaType) }
        let tasks = Dictionary(grouping: snapshot.taskSummaries.filter { $0.todo != nil }, by: \.areaID)
        let flows = Dictionary(grouping: snapshot.flows.filter { $0.todoID == nil }, by: \.areaID)
        return LazyVStack(alignment: .leading, spacing: 12) {
            Text(String(localized: "方向別"))
                .font(.headline)

            if areas.isEmpty {
                MacHistoryEmptyState()
            } else {
                ForEach(areas) { area in
                    HistoryExpandableAreaRow(
                        area: area,
                        tasks: tasks[area.areaID] ?? [],
                        isExpanded: expandedIDs.contains(area.id),
                        onToggleExpansion: { toggleAreaExpansion(area.id) },
                        onToggleCheckbox: onToggleCheckbox,
                        onEditTask: onEdit,
                        areaOnlyFlows: flows[area.areaID] ?? [],
                        onEditFlow: onEditFlow,
                        onAddTask: { onAddTask(area.areaID) }
                    )
                }
            }
        }
    }

    private func toggleAreaExpansion(_ id: UUID) {
        withAnimation(.snappy(duration: 0.2)) {
            if expandedIDs.remove(id) == nil { expandedIDs.insert(id) }
        }
    }
}

private struct MacHistoryEmptyState: View {
    var body: some View {
        ContentUnavailableView(
            String(localized: "記録なし"),
            systemImage: "clock.arrow.circlepath",
            description: Text(String(localized: "この期間には集中記録もタスクもありません。"))
        )
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }
}

struct HistoryTaskDaySection: Identifiable {
    let date: Date
    let snapshot: DayHistorySnapshot

    let tasks: [DayHistoryTaskSummary]

    var id: String { date.ISO8601Format() }
}
#endif

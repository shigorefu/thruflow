//
//  FlowMiniPlayerView.swift
//  ThruFlow
//
//

import os
import AppKit
import Combine
import SwiftData
import SwiftUI

struct FlowMiniPlayerView: View {
    enum Style {
        case header
        case dashboard
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appDayBoundary) private var dayBoundary
    @Environment(\.calendar) private var calendar
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var modelContext
    @Environment(\.locale) private var locale
    @EnvironmentObject private var activeFlowStore: ActiveFlowStore

    @Query(sort: \Area.name, order: .forward) private var areas: [Area]
    @Query(sort: \Todo.createdAt, order: .forward) private var todos: [Todo]

    @State private var wallClockRevision = Date.now
    @State private var isWindowVisible = false
    @State private var selectedTodo: Todo?
    @State private var selectedArea: Area?
    @State private var contextPersistenceRevision = 0
    @State private var showsTaskPicker = false
    @State private var activitySelection = TimerActivitySelection()
    @State private var taskPickerPanelWidth: CGFloat = 520
    @State private var showsTaskComposer = false
    @State private var presentsTaskComposerAfterPicker = false
    @State private var taskComposerPresentationTask: Task<Void, Never>?
    @State private var resultText = ""
    @State private var resultTaskTitle = ""
    @State private var showsResultTitleSuggestions = false
    @State private var highlightedResultTitleSuggestionID: String?
    @State private var resultProject: Project?
    @State private var resultTaskSwitchID: UUID?
    @FocusState private var isResultTitleFocused: Bool
    @State private var editingTaskTitleID: UUID?
    @State private var taskTitleDraft = ""
    @State private var taskCardIsPressed = false
    @FocusState private var isTaskTitleFocused: Bool
    @FocusState private var isMemoFocused: Bool

    private let style: Style
    private let taskSuggestionsBelow: Bool
    private let isVisible: Bool
    private var presentationActive: Bool { isVisible && isWindowVisible && scenePhase == .active }
    private var todayFilter: TodayTodoFilter {
        TodayTodoFilter(calendar: calendar, dayBoundary: dayBoundary)
    }

    init(style: Style = .header, taskSuggestionsBelow: Bool = false, isVisible: Bool = true) {
        self.style = style
        self.taskSuggestionsBelow = taskSuggestionsBelow
        self.isVisible = isVisible
    }

    private var activeAreas: [Area] {
        areas.filter { !$0.isArchived }
    }

    private var visibleAreas: [Area] {
        activeAreas.filter { !DefaultAreas.isTaskInbox($0) }
    }

    private var activeTodos: [Todo] {
        todos.filter { !$0.isArchived && !$0.isDeleted }
    }

    private func todayTodos(at date: Date) -> [Todo] {
        activeTodos.filter { todayFilter.includes($0, now: date) }
    }

    var body: some View {
        content
        .flowTimerTaskColors(isVisible: presentationActive)
        .background {
            FlowPlayerTimeline(appDaySchedule) { tick in
                Color.clear
                    .onChange(of: dayBoundary.day(containing: tick.date, calendar: calendar)) { _, _ in
                        guard presentationActive else { return }
                        reconcileSelectedTodo(now: tick.date)
                    }
            }
        }
        .background {
            MacWindowPresentationAnchor(onHidden: dismissTaskPopovers)
            MacWindowVisibilityAnchor { isWindowVisible = $0 }
        }
        .onChange(of: presentationActive) { _, active in
            guard active else { return }
            refreshVisiblePresentation()
        }
        .onChange(of: selectedContextRevision, initial: true) { _, _ in
            resolveSelectedContext()
        }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)
            .merge(with: NotificationCenter.default.publisher(for: .NSPersistentStoreRemoteChange))
            .receive(on: RunLoop.main)) { _ in
            guard presentationActive else { return }
            contextPersistenceRevision &+= 1
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, presentationActive else { return }
            refreshVisiblePresentation()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemClockDidChange)
            .merge(with: NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange))) { _ in
            guard presentationActive else { return }
            refreshVisiblePresentation()
        }
        .onDisappear(perform: dismissTaskPopovers)
        .onChange(of: activitySelection.id) { _, id in
            if id != nil { showsTaskPicker = false }
        }
        .onAppear {
            guard presentationActive else { return }
            refreshVisiblePresentation()
        }
        .onChange(of: activeFlowStore.pendingTaskSwitch?.id) { _, requestID in
            guard requestID != nil else {
                resultText = ""
                resultProject = nil
                return
            }
            dismissTaskPopovers()
            resultText = ""
            resultTaskTitle = activeFlowStore.memoTodo?.title ?? ""
            resultProject = nil
        }
        .onChange(of: activeFlowStore.timerState == nil) { _, isIdle in
            guard isIdle, presentationActive else { return }
            reconcileSelectedTodo()
        }
    }

    private func refreshVisiblePresentation() {
        wallClockRevision = .now
        activeFlowStore.refresh(modelContext: modelContext)
        reconcileSelectedTodo()
    }

    private var selectedContextRevision: MacFlowSelectedContextRevision {
        MacFlowSelectedContextRevision(
            isVisible: presentationActive,
            todoID: activeFlowStore.selectedTodoID,
            areaID: activeFlowStore.selectedAreaID,
            todoCount: todos.count,
            areaCount: areas.count,
            selectedTodoUpdate: todos.first { $0.id == activeFlowStore.selectedTodoID }?.updatedAt,
            selectedAreaUpdate: areas.first { $0.id == activeFlowStore.selectedAreaID }?.updatedAt,
            persistenceRevision: contextPersistenceRevision
        )
    }

    private func resolveSelectedContext() {
        guard presentationActive else { return }
        let todo = todos.first { $0.id == activeFlowStore.selectedTodoID }
        selectedTodo = todo.flatMap { !$0.isArchived && !$0.isDeleted ? $0 : nil }
        let area = areas.first { $0.id == activeFlowStore.selectedAreaID }
        selectedArea = area.flatMap { !$0.isArchived ? $0 : nil }
    }

    private func reconcileSelectedTodo(now: Date = .now) {
        activeFlowStore.reconcileSelectedTodoForCurrentDay(
            todos: activeTodos,
            areas: activeAreas,
            now: now,
            calendar: calendar,
            dayBoundary: dayBoundary
        )
    }

    @ViewBuilder
    private var content: some View {
        let memoTransition: AnyTransition = reduceMotion
            ? .identity
            : .opacity.animation(.smooth(duration: 0.22))

        ZStack(alignment: .top) {
            if activeFlowStore.pendingTaskSwitch != nil {
                resultBar
                    .transition(memoTransition)
                    .zIndex(1)
            } else if activeFlowStore.phase == .awaitingExtensionDecision {
                FlowAdaptiveDecisionBar()
            } else if activeFlowStore.phase == .awaitingResult || activeFlowStore.isAwaitingBreakMemo {
                resultBar
                    .transition(memoTransition)
                    .zIndex(1)
            } else {
                if style == .dashboard {
                    dashboardPlayer
                } else {
                    headerPlayer
                }
            }
        }
        .padding(.horizontal, style == .dashboard ? 0 : 12)
        .padding(.vertical, style == .dashboard ? 0 : 8)
        .background {
            if style != .dashboard {
                Rectangle().fill(.bar)
            }
        }
        .onTapGesture {
            dismissTaskTitleEditor()
        }
        .overlayPreferenceValue(TaskTitleEditorBoundsPreferenceKey.self) { anchor in
            GeometryReader { proxy in
                let suggestions = taskTitleSuggestions
                if let anchor, !suggestions.isEmpty {
                    let fieldBounds = proxy[anchor]
                    let panelWidth = max(fieldBounds.width, 180)

                    Color.clear
                        .frame(
                            width: panelWidth,
                            height: 0
                        )
                        .overlay(alignment: .topLeading) {
                            FlowTaskTitleSuggestions(suggestions: suggestions) { suggestion in
                                taskTitleDraft = suggestion.title
                                commitTaskTitle()
                            }
                            .frame(width: panelWidth)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        .offset(
                            x: fieldBounds.minX,
                            y: fieldBounds.maxY + 6
                        )
                }
            }
        }
    }

    private var headerPlayer: some View {
        let artworkColor = self.artworkColor
        return HStack(spacing: 12) {
            taskPickerButton
                .frame(minWidth: style == .dashboard ? 360 : 280, maxWidth: .infinity, alignment: .leading)

            modePickerButton
            FlowPlayerTimeline(displaySchedule) { tick in
                timerCluster(now: tick.date)
            }
            FlowTransportTimeline(overtimeSchedule) { tick in
                FlowMiniPlayerTransport(
                    style: style,
                    now: tick.date,
                    artworkColor: artworkColor,
                    handlePrimaryAction: handlePrimaryAction
                )
            }
        }
        .padding(.horizontal, style == .dashboard ? 18 : 14)
        .padding(.vertical, style == .dashboard ? 14 : 10)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(Color.primary.opacity(0.08))
        }
        .shadow(color: .black.opacity(0.10), radius: 14, y: 5)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            updateTaskPickerPanelWidth(width)
        }
    }

    private var dashboardPlayer: some View {
        let artworkColor = self.artworkColor
        let timerRingColor = self.timerRingColor
        return FlowTimerPanelShell(
            style: .dashboard,
            activitySelection: $activitySelection,
            timerAccessibilityLabel: String(localized: "Flowタイマー")
        ) {
            FlowPlayerTimeline(displaySchedule) { tick in
                FlowTimerPresentation(
                    progress: activeFlowStore.phaseProgress(now: tick.date),
                    tint: timerRingColor,
                    eyebrow: timerEyebrow,
                    timeText: dashboardTimerText(now: tick.date),
                    footer: timerPhaseName,
                    slices: activeFlowStore.timerRingSlices(now: tick.date)
                )
                .dial(style: .dashboard, ringAnimationMode: activeFlowStore.selectedMode)
            }
        } context: {
            taskPickerButton
        } mode: {
            modePickerButton
        } controls: {
            FlowTransportTimeline(overtimeSchedule) { tick in
                FlowMiniPlayerTransport(
                    style: style,
                    now: tick.date,
                    artworkColor: artworkColor,
                    handlePrimaryAction: handlePrimaryAction
                )
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            updateTaskPickerPanelWidth(width)
        }
    }

    private func updateTaskPickerPanelWidth(_ width: CGFloat) {
        guard width.isFinite, width > 0 else { return }
        taskPickerPanelWidth = width
    }

    private var displaySchedule: FlowPlayerSchedule {
        .display(for: activeFlowStore.timerState, active: presentationActive)
    }

    private var overtimeSchedule: FlowPlayerSchedule {
        .overtime(for: activeFlowStore.timerState, revision: wallClockRevision, active: presentationActive)
    }

    private var appDaySchedule: FlowPlayerSchedule {
        presentationActive
            ? .appDay(dayBoundary, calendar, revision: wallClockRevision)
            : .suspended(revision: wallClockRevision)
    }

    private func dashboardTimerText(now: Date) -> String {
        activeFlowStore.timerState == nil
            ? String(format: "%02d:00", activeFlowStore.selectedMode.initialFocusDurationSeconds / 60)
            : activeFlowStore.remainingText(now: now)
    }

    private var taskPickerButton: some View {
        FlowTimerContextButton(
            style: .dashboard,
            presentation: FlowTimerContextPresentation(
                symbol: flowArea?.symbolName ?? "▶",
                areaTitle: flowAreaName,
                tint: artworkColor,
                isPlaceholder: flowTaskTitleIsPlaceholder,
                showsProgress: selectedTodo != nil
            ),
            isVisuallyPressed: !reduceMotion && taskCardIsPressed,
            animatesVisualPress: true,
            accessibilityLabel: String(localized: "Flowタスクを選択"),
            action: openTaskPicker
        ) {
            taskTitleEditor
        } progress: {
            if let todo = selectedTodo {
                FlowPlayerTimeline(taskProgressSchedule(for: todo)) { tick in
                    TodoProgressControl(
                        todo: todo,
                        additionalFocusSeconds: liveSelectedTaskFocusSeconds(for: todo, now: tick.date)
                    ) {
                        if todo.setManuallyCompleted(!todo.isCompleted) {
                            guard modelContext.saveReporting(.flowUpdate) else { return }
                            if !todo.isArchived, !todo.isDeleted,
                               todo.externalTaskLink?.completionChanges?.isEmpty == false {
                                ConnectorUserActionCenter.taskCompletionCommitted(todoIDs: [todo.id], modelContext: modelContext)
                            }
                        }
                    }
                }
            }
        } detail: {
            if let todo = selectedTodo, todo.measurement != .checkbox {
                FlowPlayerTimeline(taskProgressSchedule(for: todo)) { tick in
                    Text(todoRemainingText(todo, additionalFocusSeconds: liveSelectedTaskFocusSeconds(for: todo, now: tick.date)))
                }
            }
        }
        .accessibilityIdentifier("timer.context")
        .popover(isPresented: $showsTaskPicker, arrowEdge: .bottom) {
            FlowPlayerTimeline(appDaySchedule) { tick in
                FlowTaskPickerView(
                    areas: activeAreas,
                    todos: todayTodos(at: tick.date),
                    selectedAreaID: activeFlowStore.selectedAreaID,
                    selectedTodoID: activeFlowStore.selectedTodoID,
                    activitySelection: style == .dashboard ? $activitySelection : nil,
                    onCreateTask: presentTaskComposer
                ) { area, todo in
                    activeFlowStore.selectPickerContext(
                        area: area,
                        todo: todo,
                        modelContext: modelContext,
                        calendar: calendar,
                        dayBoundary: dayBoundary
                    )
                }
                .frame(width: max(taskPickerPanelWidth, 376), height: 460)
            }
        }
        .popover(isPresented: $showsTaskComposer, arrowEdge: .trailing) {
            QuickTodoCreationPopover(
                areas: activeAreas,
                showsQuickInputLegend: false,
                suggestionsBelow: taskSuggestionsBelow,
                isPresented: $showsTaskComposer
            ) { todo in
                activeFlowStore.selectPickerContext(
                    area: todo.area,
                    todo: todo,
                    modelContext: modelContext,
                    calendar: calendar,
                    dayBoundary: dayBoundary
                )
            }
        }
        .onChange(of: showsTaskPicker) { _, isPresented in
            guard !isPresented, presentsTaskComposerAfterPicker else { return }
            presentsTaskComposerAfterPicker = false

            taskComposerPresentationTask?.cancel()
            taskComposerPresentationTask = Task { @MainActor in
                await Task.yield()
                guard !Task.isCancelled else { return }
                showsTaskComposer = true
                taskComposerPresentationTask = nil
            }
        }
        .onChange(of: selectedTodo?.id) { _, newID in
            if editingTaskTitleID != newID {
                cancelTaskTitleEdit()
            }
        }
        .onChange(of: isTaskTitleFocused) { _, isFocused in
            if !isFocused, editingTaskTitleID != nil {
                commitTaskTitle()
            }
        }
    }

    private func dismissTaskPopovers() {
        taskComposerPresentationTask?.cancel()
        taskComposerPresentationTask = nil
        presentsTaskComposerAfterPicker = false
        showsTaskPicker = false
        showsTaskComposer = false
    }

    private func presentTaskComposer() {
        presentsTaskComposerAfterPicker = true
        showsTaskPicker = false
    }

    private var modePickerButton: some View {
        FlowModeSelector(
            selection: Binding(
                get: { activeFlowStore.selectedMode },
                set: { activeFlowStore.selectMode($0, modelContext: modelContext) }
            ),
            isSelectionEnabled: activeFlowStore.canChangeMode
        )
        .frame(width: style == .dashboard ? 280 : 240)
    }

    private func timerCluster(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(timerEyebrow)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(activeFlowStore.timerState == nil ? activeFlowStore.selectedMode.compactDurationText : activeFlowStore.remainingText(now: now))
                    .font(.system(.title2, design: .monospaced).weight(.bold))
                    .foregroundStyle(.primary)
                    .monospacedDigit()

                if activeFlowStore.timerState != nil {
                    Text("/ \(activeFlowStore.selectedMode.initialFocusDurationSeconds / 60):00")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        }
        .frame(width: 130, alignment: .leading)
        .accessibilityLabel(activeFlowStore.timerState == nil ? String(localized: "Flow未開始") : String(localized: "残り時間 \(activeFlowStore.remainingText(now: now))"))
    }

    private var timerEyebrow: String {
        switch activeFlowStore.phase {
        case .focusing:
            String(localized: "集中")
        case .paused:
            String(localized: "一時停止中のFlow")
        case .breakTime:
            activeFlowStore.timerState?.isLongBreak == true ? String(localized: "長休憩") : String(localized: "休憩")
        default:
            String(localized: "待機中")
        }
    }

    private var timerPhaseName: String {
        activeFlowStore.isBreakPhase && activeFlowStore.timerState?.isLongBreak == true
            ? String(localized: "長休憩")
            : activeFlowStore.selectedMode.displayName
    }

    private var playerArtwork: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8)
                .fill(artworkColor.opacity(0.18))

            Text(flowArea?.symbolName ?? "▶")
                .font(.system(size: 22))
        }
        .frame(width: 42, height: 42)
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(artworkColor.opacity(0.24))
        }
        .accessibilityHidden(true)
    }

    private func contextLabel(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            taskTitleEditor

            Text(flowAreaName)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            if let selectedTodo, selectedTodo.measurement != .checkbox {
                Text(todoRemainingText(
                    selectedTodo,
                    additionalFocusSeconds: liveSelectedTaskFocusSeconds(for: selectedTodo, now: now)
                ))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(artworkColor)
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private var taskTitleEditor: some View {
        if let selectedTodo, editingTaskTitleID == selectedTodo.id {
            TextField(TodoDisplay.flowPlaceholder(for: selectedTodo), text: $taskTitleDraft)
                .textFieldStyle(.plain)
                .font(.headline)
                .focused($isTaskTitleFocused)
                .onSubmit(commitTaskTitle)
                .onExitCommand(perform: cancelTaskTitleEdit)
                .accessibilityLabel(String(localized: "タスク名"))
                .anchorPreference(
                    key: TaskTitleEditorBoundsPreferenceKey.self,
                    value: .bounds,
                    transform: { $0 }
                )
        } else {
            Text(flowTaskTitle)
                .font(contextTitleFont)
                .foregroundStyle(flowTaskTitleIsPlaceholder ? Color.secondary.opacity(0.7) : Color.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .contentShape(Rectangle())
                .highPriorityGesture(
                    TapGesture(count: 2)
                        .exclusively(before: TapGesture(count: 1))
                        .onEnded { gesture in
                            switch gesture {
                            case .first:
                                beginTaskTitleEdit()
                            case .second:
                                openTaskPicker()
                            }
                        }
                )
                .accessibilityAction(named: String(localized: "タスク名を編集")) {
                    beginTaskTitleEdit()
                }
                .accessibilityLabel(String(localized: "タスク名"))
        }
    }

    private func dismissTaskTitleEditor() {
        guard editingTaskTitleID != nil else { return }

        isTaskTitleFocused = false
#if os(macOS)
        MacOSFocusController.dismissCurrentEditor()
#endif
    }

    private func openTaskPicker() {
        if editingTaskTitleID != nil {
            commitTaskTitle()
        }

        if !reduceMotion { taskCardIsPressed = true }
        showsTaskPicker = true

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(90))
            taskCardIsPressed = false
        }
    }

    private func beginTaskTitleEdit() {
        guard let selectedTodo else {
            showsTaskPicker = true
            return
        }

        taskTitleDraft = selectedTodo.title
        editingTaskTitleID = selectedTodo.id
        Task { @MainActor in
            isTaskTitleFocused = true
        }
    }

    private var taskTitleSuggestions: [TaskTitleSuggestion] {
        guard isTaskTitleFocused, let selectedTodo else { return [] }
        return TaskTitleSuggestionBuilder().suggestions(
            query: taskTitleDraft,
            todos: todos,
            areaID: selectedTodo.area?.id,
            excludingTodoID: selectedTodo.id,
            limit: 3
        )
    }

    private func commitTaskTitle() {
        guard let selectedTodo, editingTaskTitleID == selectedTodo.id else {
            cancelTaskTitleEdit()
            return
        }

        let normalizedTitle = taskTitleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if selectedTodo.title != normalizedTitle {
            selectedTodo.title = normalizedTitle
            selectedTodo.updatedAt = .now
            _ = modelContext.saveReporting(.flowUpdate)
        }

        editingTaskTitleID = nil
        isTaskTitleFocused = false
    }

    private func cancelTaskTitleEdit() {
        taskTitleDraft = selectedTodo?.title ?? ""
        editingTaskTitleID = nil
        isTaskTitleFocused = false
    }

    private var flowArea: Area? {
        if let area = selectedTodo?.area {
            return area
        }

        return selectedArea
    }

    private var flowTaskTitle: String {
        if let selectedTodo {
            return TodoDisplay.flowTitle(for: selectedTodo)
        }

        if let selectedArea {
            return "(\(selectedArea.name))"
        }

        return String(localized: "具体的なタスクなし")
    }

    private var flowTaskTitleIsPlaceholder: Bool {
        if let selectedTodo {
            return selectedTodo.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        return selectedArea != nil
    }

    private var contextTitleFont: Font {
        let font: Font = .headline
        return flowTaskTitleIsPlaceholder ? font.italic() : font
    }

    private var flowAreaName: String {
        TodoDisplay.flowContextName(for: selectedTodo, area: flowArea)
    }

    private var artworkColor: Color {
        if let area = flowArea, !DefaultAreas.isTaskInbox(area) {
            return Color(hex: area.colorHex)
        }

        return .accentColor
    }

    private func todoRemainingText(_ todo: Todo, additionalFocusSeconds: Int) -> String {
        let displayedFocusSeconds = todo.recordedFocusSeconds + max(0, additionalFocusSeconds)

        switch todo.measurement {
        case .checkbox:
            return todo.isCompleted ? String(localized: "完了済み") : String(localized: "未完了")
        case .focusBlocks:
            let planned = Double(todo.plannedAmount ?? 0)
            let remaining = max(0, planned - BlockUnit.blocks(forFocusedSeconds: displayedFocusSeconds))
            let value = remaining.formatted(
                .number
                    .precision(.fractionLength(0...1))
                    .locale(locale)
            )
            return String(localized: "残り \(value) Block")
        case .minutes:
            let remainingSeconds = max(0, (todo.plannedAmount ?? 0) * 60 - displayedFocusSeconds)
            return String(localized: "残り \(Int(ceil(Double(remainingSeconds) / 60)))分")
        }
    }

    private func taskProgressSchedule(for todo: Todo) -> FlowPlayerSchedule {
        guard todo.measurement != .checkbox,
              let state = activeFlowStore.timerState, state.actualFocusDurationSeconds == nil,
              currentSegment(for: todo) != nil else { return .seconds(active: false) }
        return displaySchedule
    }

    private func currentSegment(for todo: Todo) -> FlowSegment? {
        guard activeFlowStore.phase == .focusing || activeFlowStore.phase == .paused,
              let segment = activeFlowStore.activeSession?.resolvedSegments.last(where: { $0.endedAt == nil }),
              segment.todo?.id == todo.id else { return nil }
        return segment
    }

    private func liveSelectedTaskFocusSeconds(for todo: Todo, now: Date) -> Int {
        guard let segment = currentSegment(for: todo) else { return 0 }
        return max(0, activeFlowStore.actualFocusSeconds(now: now) - segment.startFocusSeconds)
    }

    private var timerRingColor: Color {
        if activeFlowStore.phase == .paused { return .blue }
        if activeFlowStore.isBreakPhase { return Color.secondary.opacity(0.72) }
        return artworkColor
    }

    private var resultBar: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(
                activeFlowStore.pendingTaskSwitch != nil
                    ? String(localized: "メモ")
                    : String(localized: "お疲れ様です。メモを追加しますか？"),
                systemImage: "note.text"
            )
            .font(.headline)

            if activeFlowStore.pendingTaskSwitch != nil {
                Text(String(localized: "タスクを切り替える前にメモを残せます。入力中も現在のタスクの時間を記録します。"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let todo = activeFlowStore.memoTodo {
                VStack(alignment: .leading, spacing: 6) {
                    Text(String(localized: "タスク名"))
                        .font(.subheadline.weight(.medium))
                    resultTitleField(for: todo.id)
                }
            }
            FlowMemoProjectPicker(todo: activeFlowStore.memoTodo, selection: $resultProject)
                .pickerStyle(.menu)

            Text(String(localized: "取り組んだこと"))
                .font(.subheadline.weight(.medium))

            ZStack(alignment: .topLeading) {
                if resultText.isEmpty {
                    Text(String(localized: "何をしましたか？"))
                        .font(.body)
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 15)
                        .padding(.vertical, 14)
                        .allowsHitTesting(false)
                }

                TextEditor(text: $resultText)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .focused($isMemoFocused)
                    .accessibilityLabel(String(localized: "Flowメモ"))
            }
            .frame(maxWidth: .infinity, minHeight: 110, maxHeight: .infinity)
            .background(Color.primary.opacity(0.055))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.primary.opacity(0.10))
            }

            HStack(spacing: 10) {
                memoActionButton(String(localized: "キャンセル"), systemImage: "xmark") {
                    cancelMemo()
                }
                .accessibilityLabel(String(localized: "メモ入力をキャンセル"))

                Spacer(minLength: 0)

                Button {
                    submitMemo()
                } label: {
                    Label(memoSubmitTitle, systemImage: "checkmark")
                        .font(.subheadline.weight(.semibold))
                        .frame(minWidth: 132, minHeight: 38)
                        .padding(.horizontal, 10)
                        .background(Color.accentColor)
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(memoSubmitTitle)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color.primary.opacity(0.08))
        }
        .onAppear {
            resultTaskSwitchID = activeFlowStore.pendingTaskSwitch?.id
            resultTaskTitle = activeFlowStore.memoTodo?.title ?? ""
            showsResultTitleSuggestions = false
            highlightedResultTitleSuggestionID = nil
            resultProject = nil
            Task { @MainActor in
                if activeFlowStore.memoTodo != nil && resultTaskTitle.isEmpty {
                    isResultTitleFocused = true
                } else {
                    isMemoFocused = true
                }
            }
        }
        .id(activeFlowStore.pendingTaskSwitch?.id)
    }

    private func resultTitleField(for todoID: UUID) -> some View {
        let sessionID = activeFlowStore.activeSession?.id
        let taskSwitchID = activeFlowStore.pendingTaskSwitch?.id
        let query = resultTaskTitle
        let suggestions = isResultTitleFocused && showsResultTitleSuggestions
            ? TaskTitleSuggestionBuilder().suggestions(
                query: query, todos: todos, areaID: activeFlowStore.memoTodo?.area?.id,
                excludingTodoID: todoID, limit: 3, allowsEmptyQuery: true
            )
            : []

        let selectSuggestion: (TaskTitleSuggestion) -> Void = { suggestion in
            guard isResultTitleFocused, showsResultTitleSuggestions, resultTaskTitle == query,
                  activeFlowStore.activeSession?.id == sessionID,
                  activeFlowStore.pendingTaskSwitch?.id == taskSwitchID,
                  activeFlowStore.memoTodo?.id == todoID,
                  taskSwitchID != nil || activeFlowStore.isAwaitingBreakMemo || activeFlowStore.phase == .awaitingResult
            else { return }

            resultTaskTitle = suggestion.title
            showsResultTitleSuggestions = false
            highlightedResultTitleSuggestionID = nil
        }

        return TextField(String(localized: "タスク名"), text: Binding(
            get: { resultTaskTitle },
            set: { title in
                guard title != resultTaskTitle else { return }
                resultTaskTitle = title
                showsResultTitleSuggestions = true
                highlightedResultTitleSuggestionID = nil
            }
        ))
        .textFieldStyle(.roundedBorder)
        .focused($isResultTitleFocused)
        .onSubmit {
            if let suggestion = suggestions.first(where: { $0.id == highlightedResultTitleSuggestionID }) {
                selectSuggestion(suggestion)
            } else {
                isMemoFocused = true
            }
        }
        .onKeyPress(.upArrow) { moveResultTitleSuggestionHighlight(in: suggestions, by: -1) }
        .onKeyPress(.downArrow) { moveResultTitleSuggestionHighlight(in: suggestions, by: 1) }
        .onKeyPress(.escape) {
            guard !suggestions.isEmpty else { return .ignored }
            showsResultTitleSuggestions = false
            highlightedResultTitleSuggestionID = nil
            return .handled
        }
        .onChange(of: isResultTitleFocused) { _, isFocused in
            showsResultTitleSuggestions = isFocused
            highlightedResultTitleSuggestionID = nil
        }
        .background {
            TaskComposerSuggestionPanel(isPresented: !suggestions.isEmpty, showsBelow: taskSuggestionsBelow) {
                FlowTaskTitleSuggestions(
                    suggestions: suggestions,
                    highlightedID: highlightedResultTitleSuggestionID,
                    onSelect: selectSuggestion
                )
                .frame(width: taskSuggestionsBelow ? 270 : 320)
            }
        }
    }

    private func moveResultTitleSuggestionHighlight(
        in suggestions: [TaskTitleSuggestion],
        by offset: Int
    ) -> KeyPress.Result {
        guard !suggestions.isEmpty else { return .ignored }

        if let index = suggestions.firstIndex(where: { $0.id == highlightedResultTitleSuggestionID }) {
            let nextIndex = min(max(index + offset, 0), suggestions.count - 1)
            highlightedResultTitleSuggestionID = suggestions[nextIndex].id
        } else {
            highlightedResultTitleSuggestionID = offset < 0 ? suggestions.last?.id : suggestions.first?.id
        }
        return .handled
    }

    private func memoActionButton(
        _ title: String,
        systemImage: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 38)
                .padding(.horizontal, 12)
                .background(Color.primary.opacity(0.07))
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }

    private var hasMemoText: Bool {
        !resultText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var memoSubmitTitle: String {
        hasMemoText
            ? String(localized: "メモを保存して続ける")
            : String(localized: "メモなしで送信")
    }

    private func handlePrimaryAction() {
        switch activeFlowStore.phase {
        case .idle, .configured, .completed:
            FlowPerformanceSignposts.signposter.emitEvent("MacFlowStartPressed")
            let area = resolvedStartArea()
            let todo = selectedTodo

            activeFlowStore.configure(area: area, todo: todo)
            activeFlowStore.start(
                area: area,
                todo: todo,
                modelContext: modelContext
            )
        case .focusing:
            if activeFlowStore.isFocusOvertime(now: .now) {
                activeFlowStore.requestBreakMemo(modelContext: modelContext)
            } else {
                activeFlowStore.pause(modelContext: modelContext)
            }
        case .paused:
            activeFlowStore.resume(modelContext: modelContext)
        case .breakTime:
            activeFlowStore.startNextFlow(
                area: resolvedStartArea(),
                todo: selectedTodo,
                modelContext: modelContext
            )
        case .awaitingExtensionDecision:
            activeFlowStore.finish(modelContext: modelContext)
        case .awaitingResult:
            submitResult()
        }
    }

    private func submitResult() {
        let didSave: Bool
        if let requestID = resultTaskSwitchID {
            guard activeFlowStore.pendingTaskSwitch?.id == requestID else { return }
            didSave = activeFlowStore.completeTaskSwitchMemo(
                resultText, taskTitle: resultTaskTitle, taskProject: resultProject, modelContext: modelContext
            )
        } else if activeFlowStore.pendingTaskSwitch != nil {
            return
        } else if activeFlowStore.isAwaitingBreakMemo {
            didSave = activeFlowStore.completeBreakMemo(
                resultText, taskTitle: resultTaskTitle, taskProject: resultProject, modelContext: modelContext
            )
        } else {
            didSave = activeFlowStore.completeResult(
                resultText, taskTitle: resultTaskTitle, taskProject: resultProject, modelContext: modelContext
            )
        }
        if didSave {
            resultText = ""
            resultProject = nil
        }
    }

    private func submitMemo() {
        submitResult()
    }

    private func cancelMemo() {
        resultText = ""
        resultProject = nil
        if let requestID = resultTaskSwitchID {
            guard activeFlowStore.pendingTaskSwitch?.id == requestID else { return }
            activeFlowStore.cancelTaskSwitchMemo()
        } else if activeFlowStore.pendingTaskSwitch != nil {
            return
        } else if activeFlowStore.isAwaitingBreakMemo {
            activeFlowStore.cancelBreakMemo()
        } else {
            activeFlowStore.cancelResultMemo(modelContext: modelContext)
        }
    }

    private func resolvedStartArea() -> Area {
        if let selectedArea {
            return selectedArea
        }

        if let area = selectedTodo?.area, !area.isArchived {
            return area
        }

        if let taskInbox = DefaultAreas.existingTaskInbox(in: activeAreas) {
            return taskInbox
        }

        let taskInbox = DefaultAreas.makeTaskInbox()
        modelContext.insert(taskInbox)
        return taskInbox
    }

    private func todoMenuTitle(_ todo: Todo) -> String {
        if todo.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return TodoDisplay.title(for: todo)
        }

        let taskText = TodoDisplay.title(for: todo)

        guard let area = todo.area else {
            return taskText
        }

        guard !DefaultAreas.isTaskInbox(area) else {
            return taskText
        }

        return "\(taskText)（\(area.name)）"
    }
}

private struct MacFlowSelectedContextRevision: Equatable {
    let isVisible: Bool
    let todoID: UUID?
    let areaID: UUID?
    let todoCount: Int
    let areaCount: Int
    let selectedTodoUpdate: Date?
    let selectedAreaUpdate: Date?
    let persistenceRevision: Int
}

private struct TaskTitleEditorBoundsPreferenceKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

#Preview {
    FlowMiniPlayerView()
        .environmentObject(ActiveFlowStore())
        .modelContainer(for: [Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self], inMemory: true)
}

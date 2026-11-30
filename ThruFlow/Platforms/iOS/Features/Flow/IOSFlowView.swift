import SwiftData
import SwiftUI

struct IOSFlowView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.calendar) private var calendar
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appDayBoundary) private var dayBoundary
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var activeFlowStore: ActiveFlowStore

    let cards: IOSFlowDashboardCards
    let isVisible: Bool
    let open: (IOSAppRoute) -> Void

    @State private var showsContextPicker = false
    @State private var showsMemo = false
    @State private var presentedTaskSwitchID: UUID?
    @State private var isMemoDismissing = false
    @State private var showsTaskComposer = false
    @State private var editorMode: IOSTaskEditorMode?
    @State private var selectedHistoryItem: HistoryCalendarItem?

    private var presentationActive: Bool {
        isVisible && scenePhase == .active
    }

    private var visualizationActive: Bool {
        presentationActive && !showsContextPicker && !showsMemo && editorMode == nil && selectedHistoryItem == nil
    }

    init(
        isVisible: Bool = true,
        cards: IOSFlowDashboardCards,
        open: @escaping (IOSAppRoute) -> Void
    ) {
        self.isVisible = isVisible
        self.cards = cards
        self.open = open
    }

    var body: some View {
        dashboardContent
        .background {
            if presentationActive {
                IOSFlowDashboardData(cards: cards).equatable()
            }
        }
        .iosCenteredNavigationTitle(String(localized: "Flow"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        open(.connectors)
                    } label: {
                        Label {
                            Text(String(localized: "コネクタ"))
                        } icon: {
                            Image(systemName: "puzzlepiece.extension")
                        }
                    }
                    .accessibilityIdentifier("connectors.open")

                    Button {
                        open(.settings)
                    } label: {
                        Label(String(localized: "設定"), systemImage: "gearshape")
                    }
                } label: {
                    IOSMoreMenuLabel()
                }
                .accessibilityLabel(String(localized: "その他"))
                .accessibilityIdentifier("flow.more")
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if showsTaskComposer {
                taskComposer
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
                    .transition(reduceMotion ? .identity : .offset(y: 12).combined(with: .opacity))
                    .background {
                        Rectangle()
                            .fill(.background)
                            .ignoresSafeArea()
                    }
            }
        }
        .sheet(isPresented: $showsContextPicker, onDismiss: presentMemoIfNeeded) {
            NavigationStack {
                IOSFlowContextPicker(
                    todos: todayTodos,
                    areas: activeAreas,
                    selectedTodoID: activeFlowStore.selectedTodoID,
                    selectedAreaID: activeFlowStore.selectedAreaID
                ) { area, todo in
                    select(area: area, todo: todo)
                    showsContextPicker = false
                }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showsMemo, onDismiss: {
            presentedTaskSwitchID = nil
            isMemoDismissing = false
            presentMemoIfNeeded()
        }) {
            IOSFlowMemoView(
                isBreakMemo: activeFlowStore.isAwaitingBreakMemo,
                isTaskSwitchMemo: presentedTaskSwitchID != nil,
                todo: activeFlowStore.memoTodo,
                cancel: cancelMemo,
                submit: submitMemo
            )
            .presentationDetents([.medium, .large])
            .interactiveDismissDisabled(presentedTaskSwitchID != nil)
        }
        .transaction(value: showsMemo) { transaction in
            if reduceMotion {
                transaction.disablesAnimations = true
            }
        }
        .sheet(item: $editorMode) { mode in
            NavigationStack {
                IOSTaskEditorView(mode: mode, areas: activeAreas)
            }
        }
        .sheet(item: $selectedHistoryItem) { item in
            IOSHistoryItemDetail(item: item)
                .presentationDetents(item.kind == .flow ? [.large] : [.medium])
        }
        .task(id: presentationActive) {
            guard presentationActive else { return }
            await Task.yield()
            guard !Task.isCancelled else { return }
            presentMemoIfNeeded()
        }
        .onChange(of: activeFlowStore.isAwaitingBreakMemo) { _, _ in
            presentMemoIfNeeded()
        }
        .onChange(of: activeFlowStore.pendingTaskSwitch?.id) { _, _ in
            presentMemoIfNeeded()
        }
        .onChange(of: activeFlowStore.phase) { _, _ in
            presentMemoIfNeeded()
        }
        .onChange(of: isVisible) { _, newValue in
            // Suspending the scene must preserve a presented editor and its draft.
            guard !newValue, scenePhase == .active else { return }
            selectedHistoryItem = nil
        }
    }

    private var dashboardContent: some View {
        ScrollView {
            IOSFlowDashboardLayout(allowsColumns: horizontalSizeClass == .regular && !dynamicTypeSize.isAccessibilitySize) {
                IOSFlowTodayCard(
                    cards: cards,
                    isVisible: visualizationActive,
                    onOpenHistory: inspectTimelineSelection
                )
                IOSFlowPlayerSection(
                    cards: cards,
                    isVisible: visualizationActive,
                    onOpenContextPicker: { showsContextPicker = true },
                    onEditTodo: { editorMode = .edit($0) },
                    onToggleTodoCompletion: toggleTodoCompletion,
                    onSelectMode: { activeFlowStore.selectMode($0, modelContext: modelContext) },
                    onTransportAction: handleTransportAction
                )
                #if DEBUG
                .modifier(IOSFlowScreenshotTimerTarget())
                #endif
                IOSFlowTasksCard(
                    cards: cards,
                    onAddTask: presentTaskComposer,
                    onOpenTasks: { open(.tasks) },
                    onEditTodo: { editorMode = .edit($0) }
                )
                statisticsCard()
            }
            .frame(maxWidth: 1_200)
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity)
        }
        .iosFlowScrollViewport()
        #if DEBUG
        .modifier(IOSFlowScreenshotFraming(
            isReady: isVisible && cards.isLoaded && cards.todoGroups != nil
        ))
        #endif
        .background(backgroundColor.ignoresSafeArea())
    }

    private func statisticsCard() -> some View {
        IOSDashboardStatisticsView(cards: cards, isVisible: visualizationActive)
    }

    private var activeAreas: [Area] { cards.activeAreas }

    private var todayTodos: [Todo] {
        cards.todoGroups?.all ?? []
    }

    private var selectedTodo: Todo? { cards.selectedTodo }
    private var selectedArea: Area? { cards.selectedArea }

    private var tint: Color {
        if activeFlowStore.isBreakPhase { return Color.secondary }
        return Color(hex: selectedArea?.colorHex ?? "#007AFF")
    }

    private var backgroundColor: Color {
        tint.opacity(activeFlowStore.timerState == nil ? 0.025 : 0.055)
    }

    private func select(area: Area, todo: Todo?) {
        activeFlowStore.selectPickerContext(
            area: area, todo: todo, modelContext: modelContext,
            calendar: calendar, dayBoundary: dayBoundary
        )
    }

    private func inspectTimelineSelection(_ selection: IOSFlowTimelineSelection) {
        guard let recentRecords = cards.recentRecords else { return }
        let today = dayBoundary.day(containing: .now, calendar: calendar)
        let interval = dayBoundary.interval(for: today, calendar: calendar)
        let items = HistoryCalendarBuilder(calendar: calendar)
            .build(
                interval: interval,
                sessions: recentRecords.sessions,
                breaks: recentRecords.breaks,
                referenceDate: .now
            )
            .items
        let resolver = FlowDashboardHistoryItemResolver()

        switch selection {
        case .segment(let segment):
            selectedHistoryItem = resolver.item(for: segment, in: items)
        case .flowBreak(let flowBreak):
            selectedHistoryItem = resolver.item(for: flowBreak, in: items)
        }
    }

    private func toggleTodoCompletion(_ todo: Todo) {
        if todo.setManuallyCompleted(!todo.isCompleted) {
            guard modelContext.saveReporting(.flowUpdate) else { return }
            if !todo.isArchived, !todo.isDeleted,
               todo.externalTaskLink?.completionChanges?.isEmpty == false {
                ConnectorUserActionCenter.taskCompletionCommitted(
                    todoIDs: [todo.id], modelContext: modelContext
                )
            }
        }
    }

    private func handleTransportAction(_ action: FlowTimerPanelAction) {
        switch action {
        case .seekBackward:
            activeFlowStore.seekBackward(modelContext: modelContext)
        case .primary:
            primaryAction()
        case .seekForward:
            activeFlowStore.seekForward(modelContext: modelContext)
        case .destroy:
            activeFlowStore.destroy(modelContext: modelContext)
        case .stop:
            activeFlowStore.stop(modelContext: modelContext)
            presentMemoIfNeeded()
        case .startBreak:
            activeFlowStore.requestBreakMemo(modelContext: modelContext)
            presentMemoIfNeeded()
        }
    }

    private func primaryAction() {
        if activeFlowStore.isBreakPhase {
            guard let area = selectedArea else { return }
            activeFlowStore.startNextFlow(
                area: area,
                todo: selectedTodo,
                modelContext: modelContext
            )
            return
        }

        if let state = activeFlowStore.timerState {
            if state.phase == .paused {
                activeFlowStore.resume(modelContext: modelContext)
            } else if activeFlowStore.isFocusOvertime(now: .now) {
                activeFlowStore.requestBreakMemo(modelContext: modelContext)
                presentMemoIfNeeded()
            } else {
                activeFlowStore.pause(modelContext: modelContext)
            }
            return
        }

        guard let area = selectedArea else { return }
        activeFlowStore.start(area: area, todo: selectedTodo, modelContext: modelContext)
    }

    private func presentMemoIfNeeded() {
        guard presentationActive, !showsContextPicker, !isMemoDismissing else { return }
        if showsMemo, let requestID = presentedTaskSwitchID {
            if activeFlowStore.pendingTaskSwitch?.id != requestID { dismissMemo() }
            return
        }
        guard !showsMemo else { return }
        presentedTaskSwitchID = activeFlowStore.pendingTaskSwitch?.id
        showsMemo = presentedTaskSwitchID != nil || activeFlowStore.isAwaitingBreakMemo
            || activeFlowStore.phase == .awaitingResult
    }

    private func cancelMemo() {
        if let requestID = presentedTaskSwitchID {
            if activeFlowStore.pendingTaskSwitch?.id == requestID {
                activeFlowStore.cancelTaskSwitchMemo()
            }
        } else if activeFlowStore.isAwaitingBreakMemo {
            activeFlowStore.cancelBreakMemo()
        } else {
            activeFlowStore.cancelResultMemo(modelContext: modelContext)
        }
        dismissMemo()
    }

    private func submitMemo(_ memo: String?, taskTitle: String?, project: Project?) {
        let didSave: Bool
        if let requestID = presentedTaskSwitchID {
            guard activeFlowStore.pendingTaskSwitch?.id == requestID else {
                dismissMemo()
                return
            }
            didSave = activeFlowStore.completeTaskSwitchMemo(
                memo, taskTitle: taskTitle, taskProject: project, modelContext: modelContext
            )
        } else if activeFlowStore.isAwaitingBreakMemo {
            didSave = activeFlowStore.completeBreakMemo(memo, taskTitle: taskTitle, taskProject: project, modelContext: modelContext)
        } else {
            didSave = activeFlowStore.completeResult(memo, taskTitle: taskTitle, taskProject: project, modelContext: modelContext)
        }
        if didSave { dismissMemo() }
    }

    private func dismissMemo() {
        isMemoDismissing = true
        showsMemo = false
    }

    private func presentTaskComposer() {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) {
            showsTaskComposer = true
        }
    }

    private func dismissTaskComposer() {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.20)) {
            showsTaskComposer = false
        }
    }

    private var taskComposer: some View {
        IOSTaskComposer(
            areas: activeAreas,
            onClose: dismissTaskComposer
        )
    }

}

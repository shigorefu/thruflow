//
//  DayHistoryView.swift
//  ThruFlow
//
//

import Combine
import SwiftData
import SwiftUI

struct DayHistoryView: View {
    @Environment(\.appDayBoundary) private var dayBoundary
    @Environment(\.calendar) private var calendar
    @EnvironmentObject private var editorWindows: MacEditorWindows
    @Environment(\.openWindow) private var openWindow
    @Environment(\.locale) private var locale
    @Environment(\.modelContext) private var modelContext

    private let initialDate: Date
    private let navigationRevision: Int
    private let isVisible: Bool
    private let isWindowVisible: Bool
    private var presentationActive: Bool { isVisible && isWindowVisible }
    @State private var startsDataSource = false
    @State private var calendarReferenceDate = Date.now
    @State private var dataCache: [MacHistoryCacheEntry] = []
    @State private var projectionCache: [MacHistoryProjectionResult] = []
    @State private var failedRequest: MacHistoryRequest?

    @State private var selectedDate: Date
    @State private var selectedMode: DayHistoryMode = .calendar
    @State private var selectedRange: HistoryCalendarRange = .week
    @State private var visibleTaskTypes = Set(AreaType.allCases)
    @State private var visibleAreaTypes = Set(AreaType.allCases)
    @State private var searchText = ""
    @State private var isSearchPresented = false
    @State private var expandedTaskIDs: Set<String> = []
    @State private var expandedAreaIDs: Set<UUID> = []
    @State private var editingTodo: Todo?
    @State private var inspectedFlow: DayHistoryFlow?
    @State private var manualFlowRequest: HistoryManualFlowRequest?
    @State private var taskArea: Area?

    private let onClose: (() -> Void)?

    private var isSearching: Bool {
        DatabaseSearchQuery(text: searchText).isActive
    }

    private var periodInterval: DateInterval {
        selectedRange.interval(containing: selectedDate, calendar: calendar, dayBoundary: dayBoundary)
    }

    private var request: MacHistoryRequest {
        let miniCalendar = selectedRange == .month
            ? nil
            : HistoryMiniCalendar.displayedInterval(containing: selectedDate, calendar: calendar)
        return MacHistoryRequest(
            period: isSearching ? nil : periodInterval,
            miniCalendar: isSearching ? nil : miniCalendar,
            calendar: calendar
        )
    }

    private var currentData: MacHistoryData? {
        dataCache.first { $0.request == request }?.data
    }

    private var sessions: [FlowSession] { currentData?.sessions ?? [] }
    private var breaks: [FlowBreak] { currentData?.breaks ?? [] }
    private var todos: [Todo] { currentData?.todos ?? [] }
    private var areas: [Area] { currentData?.areas ?? [] }

    private var reportInput: HistoryReportInput {
        HistoryReportInput(interval: periodInterval, calendar: calendar,
                           dayBoundaryHour: dayBoundary.hour, searchText: searchText)
    }

    private var projectionKey: MacHistoryProjectionKey? {
        guard let currentData else { return nil }
        return MacHistoryProjectionKey(
            input: reportInput,
            revision: currentData.revision,
            referenceDate: selectedMode == .calendar && HistoryCalendarRefreshPolicy.needsReferenceDate(
                breaks: breaks, interval: isSearching ? nil : periodInterval
            ) ? calendarReferenceDate : nil,
            includesCalendar: selectedMode == .calendar,
            includesAggregates: selectedMode != .calendar || (!isSearching && selectedRange == .day),
            includesWeeklySections: !isSearching && selectedMode == .tasks && selectedRange == .week
        )
    }

    private var exactProjection: MacHistoryProjectionResult? {
        projectionCache.first { $0.key == projectionKey }
    }

    private var currentProjection: MacHistoryProjectionResult? {
        exactProjection ?? projectionKey.flatMap { key in
            projectionCache.first { $0.key.matchesContent(of: key) }
        }
    }

    // Keep the displayed calendar mounted while its replacement is being projected.
    // Only the exact data revision may contribute a retained aggregate report.
    private var displayedCalendarProjection: MacHistoryProjectionResult? {
        if let currentProjection { return currentProjection }
        guard let key = projectionKey else { return nil }
        return projectionCache.first {
            $0.key.input == key.input && $0.key.includesCalendar
                && $0.key.includesAggregates == key.includesAggregates
        }
    }

    private var nextCalendarRefresh: Date? {
        guard presentationActive, selectedMode == .calendar, !isSearching, selectedRange != .month else { return nil }
        return HistoryCalendarRefreshPolicy.nextRefresh(
            items: currentProjection?.calendarItems ?? [],
            visibleKinds: Set(HistoryCalendarItemKind.allCases),
            after: calendarReferenceDate
        )
    }

    private var runsCalendarClock: Bool { nextCalendarRefresh != nil }

    private var hasLoadedPresentation: Bool { currentData != nil && currentProjection != nil }

    init(
        initialDate: Date = .now,
        navigationRevision: Int = 0,
        isVisible: Bool = true,
        isWindowVisible: Bool = true,
        onClose: (() -> Void)? = nil
    ) {
        self.initialDate = initialDate
        self.navigationRevision = navigationRevision
        self.isVisible = isVisible
        self.isWindowVisible = isWindowVisible
        _selectedDate = State(initialValue: Calendar.current.startOfDay(for: initialDate))
        self.onClose = onClose
    }

    private var periodReport: HistoryPeriodReport {
        currentProjection?.report ?? HistoryPeriodReport(snapshot: DayHistorySnapshot(
            date: periodInterval.start, interval: periodInterval, flows: [], completedTasks: [], relevantTodos: []
        ))
    }

    private var snapshot: DayHistorySnapshot { periodReport.snapshot }

    var body: some View {
        VStack(spacing: 0) {
            if isVisible {
                modeContent
                    .productContentFade(on: selectedMode)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .clipped()
        .toolbar {
            if isVisible {
                ToolbarItem(placement: .navigation) {
                    if let onClose {
                        Button(action: onClose) {
                            Image(systemName: "chevron.left")
                        }
                        .help(String(localized: "統計に戻る"))
                        .accessibilityLabel(String(localized: "統計に戻る"))
                    }
                }

                if !isSearching {
                    ToolbarItem(placement: .principal) {
                        rangePicker
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }

                ToolbarItem(placement: .primaryAction) {
                    modePicker
                }

                if selectedMode != .calendar {
                    ToolbarItem(placement: .primaryAction) {
                        contextualFilterMenu
                    }
                }

                ToolbarSpacer(.fixed, placement: .primaryAction)

                ToolbarItem(placement: .primaryAction) {
                    Button(action: toggleHistoryRecord) {
                        Label(String(localized: "記録を追加"), systemImage: "plus")
                            .labelStyle(.iconOnly)
                    }
                    .help(String(localized: "記録を追加"))
                    .accessibilityIdentifier("history.addRecord")
                }

                ToolbarSpacer(.fixed, placement: .primaryAction)

                ToolbarItem(placement: .primaryAction) {
                    MacToolbarSearchControl(text: $searchText, isPresented: $isSearchPresented)
                }
            }
        }
        .background {
            if presentationActive && startsDataSource {
                let requested = request
                MacHistoryDataSource(request: requested) { result in
                    guard requested == request else { return }
                    switch result {
                    case .success(let data):
                        dataCache.removeAll { $0.request == requested }
                        dataCache.insert(MacHistoryCacheEntry(request: requested, data: data), at: 0)
                        if dataCache.count > 4 { dataCache.removeLast() }
                        failedRequest = nil
                    case .failure(let error):
                        failedRequest = requested
                        PersistenceIssueCenter.shared.log(error, operation: .dataLoad)
                    }
                }
                .id(requested)
                if exactProjection == nil, let key = projectionKey, let data = currentData {
                    MacHistoryProjection(key: key, data: data, retainedReport: currentProjection?.report) { projection in
                        guard presentationActive, projection.key == projectionKey else { return }
                        projectionCache.removeAll { $0.key == projection.key }
                        projectionCache.insert(projection, at: 0)
                        if projectionCache.count > 4 { projectionCache.removeLast() }
                    }
                }
            }
        }
        .task(id: presentationActive) {
            guard presentationActive else {
                startsDataSource = false
                return
            }
            await Task.yield()
            guard !Task.isCancelled else { return }
            startsDataSource = true
        }
        .task(id: runsCalendarClock) {
            guard runsCalendarClock else { return }
            while !Task.isCancelled, let deadline = nextCalendarRefresh {
                do { try await Task.sleep(for: .seconds(max(0.01, deadline.timeIntervalSinceNow))) }
                catch { return }
                guard !Task.isCancelled, presentationActive else { return }
                calendarReferenceDate = .now
            }
        }
        .onChange(of: presentationActive, initial: true) { _, visible in
            if visible { calendarReferenceDate = .now }
        }
        .onChange(of: runsCalendarClock) { _, running in
            if running { calendarReferenceDate = .now }
        }
        .onChange(of: reportInput) { _, _ in
            if presentationActive { calendarReferenceDate = .now }
        }
        .onChange(of: selectedMode) { _, _ in
            if presentationActive { calendarReferenceDate = .now }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemClockDidChange)
            .merge(with: NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange))
            .receive(on: RunLoop.main)) { _ in
                if presentationActive { calendarReferenceDate = .now }
        }
        .onChange(of: isSearching) { _, isSearching in
            if !isSearching {
                dataCache.removeAll { $0.request.period == nil }
                projectionCache.removeAll { $0.key.input.isSearching }
            }
        }
        .onChange(of: navigationRevision) { _, _ in
            selectedDate = calendar.startOfDay(for: initialDate)
            selectedMode = .calendar
            selectedRange = .week
            searchText = ""
        }
        .macTaskEditor(item: $editingTodo)
        .sheet(item: $inspectedFlow) { flow in
            FlowHistoryInspectorView(
                session: flow.session,
                segment: flow.segment
            )
        }
        .sheet(item: $manualFlowRequest) { request in
            ManualFlowCreationView(
                startedAt: request.startedAt,
                todo: request.todo,
                locksTodo: true,
                onDismiss: { manualFlowRequest = nil }
            )
            .frame(minWidth: 420, idealWidth: 480, minHeight: 430, idealHeight: 500)
        }
        .onChange(of: taskArea?.id) { _, _ in
            guard let area = taskArea else { return }
            editorWindows.open(.task(.init(mode: .create, fixedArea: area,
                                          scheduledDate: selectedDate)), using: openWindow)
            taskArea = nil
        }
    }

    private var calendarNavigation: MacCalendarNavigation {
        MacCalendarNavigation(
            title: dateTitle,
            onPrevious: { moveHistoryPeriod(by: -1) },
            onToday: moveHistoryToToday,
            onNext: { moveHistoryPeriod(by: 1) }
        )
    }

    private var modePicker: some View {
        Menu {
            Picker(String(localized: "履歴表示"), selection: $selectedMode) {
                ForEach(DayHistoryMode.allCases) { mode in
                    Label(mode.displayName, systemImage: modeSymbol(mode)).tag(mode)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Label(selectedMode.displayName, systemImage: modeSymbol(selectedMode))
        }
        .labelStyle(.iconOnly)
        .help(selectedMode.displayName)
        .accessibilityLabel(String(localized: "履歴表示"))
        .accessibilityValue(selectedMode.displayName)
    }

    private func modeSymbol(_ mode: DayHistoryMode) -> String {
        switch mode {
        case .calendar: "calendar"
        case .tasks: "checklist"
        case .areas: ProductSymbol.area
        }
    }

    private var rangePicker: some View {
        Picker(String(localized: "期間"), selection: $selectedRange) {
            ForEach(HistoryCalendarRange.allCases) { range in
                Text(range.displayName).tag(range)
            }
        }
        .macCalendarPeriodPicker(selection: selectedRange)
        .accessibilityLabel(String(localized: "履歴の期間"))
    }

    @ViewBuilder
    private var contextualFilterMenu: some View {
        switch selectedMode {
        case .calendar:
            EmptyView()
        case .tasks:
            HistoryAggregateFilterMenu(visibleTypes: $visibleTaskTypes)
        case .areas:
            HistoryAggregateFilterMenu(visibleTypes: $visibleAreaTypes)
        }
    }

    @ViewBuilder
    private var modeContent: some View {
        if isSearching {
            if hasLoadedPresentation {
                globalSearchContent
            } else {
                loadStatus
            }
        } else {
            switch selectedMode {
            case .calendar:
                let displayed = displayedCalendarProjection
                HistoryCalendarView(
                    selectedDate: $selectedDate,
                    range: $selectedRange,
                    sessions: sessions,
                    calendarItems: displayed?.calendarItems ?? [],
                    hasLoaded: displayed != nil,
                    loadFailed: failedRequest == request,
                    navigation: calendarNavigation,
                    sidebarSummary: selectedRange == .day && hasLoadedPresentation
                        ? AnyView(daySidebarSummary(periodReport))
                        : nil,
                    onAddRecord: presentHistoryRecord
                )
            case .tasks:
                let report = periodReport
                aggregateWorkspace(report) { tasksContent(report) }
            case .areas:
                let report = periodReport
                aggregateWorkspace(report) { areasContent(report) }
            }
        }
    }

    @ViewBuilder
    private var loadStatus: some View {
        if failedRequest == request {
            ContentUnavailableView(
                String(localized: "データを読み込めませんでした。"),
                systemImage: "exclamationmark.circle"
            )
        } else {
            FeatureLoadingIndicator()
        }
    }

    @ViewBuilder
    private var globalSearchContent: some View {
        switch selectedMode {
        case .calendar:
            let results = currentProjection?.calendarItems ?? []
            if results.isEmpty {
                ContentUnavailableView.search(text: searchText)
            } else {
                List(results) { item in
                    Button {
                        openGlobalHistoryItem(item)
                    } label: {
                        MacHistoryGlobalSearchRow(item: item)
                    }
                    .buttonStyle(.plain)
                    .listRowSeparator(.hidden)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        case .tasks:
            let report = periodReport
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    MacHistoryPeriodSummary(snapshot: report.snapshot)
                    tasksContent(report)
                }
                .frame(maxWidth: 920, alignment: .leading)
                .padding(16)
            }
        case .areas:
            let report = periodReport
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    MacHistoryPeriodSummary(snapshot: report.snapshot)
                    areasContent(report)
                }
                .frame(maxWidth: 920, alignment: .leading)
                .padding(16)
            }
        }
    }

    private func aggregateWorkspace<Content: View>(_ report: HistoryPeriodReport, @ViewBuilder content: @escaping () -> Content) -> some View {
        GeometryReader { geometry in
            if geometry.size.width >= 900 {
                HStack(spacing: 0) {
                    aggregateList(content: content)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    Divider()

                    aggregateInspector(report)
                        .frame(
                            width: MacCalendarSidebarLayout.width(
                                for: dateTitle,
                                in: geometry.size.width,
                                preferredFraction: 0.30
                            )
                        )
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        calendarNavigation
                        MacCalendarPage(period: selectedRange) {
                            aggregatePeriodPicker
                        }
                        aggregatePage {
                            VStack(alignment: .leading, spacing: 18) {
                                MacHistoryPeriodSummary(snapshot: report.snapshot)
                                content()
                            }
                        }
                    }
                    .padding(16)
                }
            }
        }
    }

    private func aggregateList<Content: View>(@ViewBuilder content: @escaping () -> Content) -> some View {
        ScrollView {
            aggregatePage {
                content()
                    .frame(maxWidth: 920, alignment: .leading)
                    .padding(16)
            }
        }
    }

    private func aggregatePage<Content: View>(@ViewBuilder content: @escaping () -> Content) -> some View {
        let ready = hasLoadedPresentation
        return MacCalendarPage(
            period: selectedRange, isReady: ready, loadFailed: failedRequest == request, content: content
        )
        .frame(minHeight: ready ? nil : 220)
    }

    private func aggregateInspector(_ report: HistoryPeriodReport) -> some View {
        VStack(spacing: 0) {
            calendarNavigation
                .padding([.top, .horizontal], 16)
            ScrollView {
                MacCalendarPage(period: selectedRange) {
                    VStack(spacing: 0) {
                        aggregatePeriodPicker
                            .padding(16)
                        Divider()
                        if hasLoadedPresentation {
                            VStack(alignment: .leading, spacing: 12) {
                                Text(periodSummaryTitle)
                                    .font(.headline)
                                MacHistoryPeriodSummary(snapshot: report.snapshot)
                            }
                            .padding(16)
                        }
                    }
                }
            }
        }
        .background(Color.secondary.opacity(0.035))
    }

    private func daySidebarSummary(_ report: HistoryPeriodReport) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(String(localized: "この日の記録"))
                .font(.headline)
            MacHistoryPeriodSummary(snapshot: report.snapshot)
        }
    }

    private func tasksContent(_ report: HistoryPeriodReport) -> some View {
        MacHistoryTaskBreakdown(
            report: report,
            weeklySections: weeklyTaskSections,
            visibleTypes: visibleTaskTypes,
            isDay: selectedRange == .day,
            expandedIDs: $expandedTaskIDs,
            onToggleCheckbox: toggleCheckbox,
            onEdit: { editingTodo = $0 },
            onEditFlow: { inspectedFlow = $0 },
            onAddFlow: { presentManualFlow(for: $0) }
        )
    }

    private func areasContent(_ report: HistoryPeriodReport) -> some View {
        MacHistoryAreaBreakdown(
            report: report,
            visibleTypes: visibleAreaTypes,
            expandedIDs: $expandedAreaIDs,
            onToggleCheckbox: toggleCheckbox,
            onEdit: { editingTodo = $0 },
            onEditFlow: { inspectedFlow = $0 },
            onAddTask: { taskArea = area(withID: $0) }
        )
    }

    private var dateTitle: String {
        switch selectedRange {
        case .day:
            if calendar.isDateInToday(selectedDate) {
                return String(localized: "今日・\(fullDateFormatter.string(from: selectedDate))")
            }
            return fullDateFormatter.string(from: selectedDate)
        case .week:
            let interval = selectedRange.interval(
                containing: selectedDate,
                calendar: calendar,
                dayBoundary: dayBoundary
            )
            let end = interval.end.addingTimeInterval(-1)
            return "\(shortDateFormatter.string(from: interval.start))–\(shortDateFormatter.string(from: end))"
        case .month:
            return selectedDate.formatted(.dateTime.locale(locale).year().month(.wide))
        }
    }

    private var fullDateFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate("yMdE")
        return formatter
    }

    private var shortDateFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate("Md")
        return formatter
    }

    @ViewBuilder
    private var aggregatePeriodPicker: some View {
        let indicatorSource = HistoryMiniCalendarIndicatorSource.filteredFlowHistory(
            selectedMode == .tasks ? visibleTaskTypes : visibleAreaTypes
        )

        switch selectedRange {
        case .day:
            HistoryMiniCalendar(
                selectedDate: $selectedDate,
                indicatorSource: indicatorSource,
                historySessions: sessions
            )
        case .week:
            HistoryMiniCalendar(
                selectedDate: $selectedDate,
                selectionMode: .week,
                indicatorSource: indicatorSource,
                historySessions: sessions
            )
        case .month:
            HistoryYearMonthPicker(selectedDate: $selectedDate)
        }
    }

    private var periodSummaryTitle: String {
        switch selectedRange {
        case .day: String(localized: "この日の記録")
        case .week: String(localized: "この週の記録")
        case .month: String(localized: "この月の記録")
        }
    }

    private var weeklyTaskSections: [HistoryTaskDaySection] {
        (currentProjection?.weeklySections ?? []).compactMap { section in
            let tasks = section.tasks.filter { visibleTaskTypes.contains($0.areaType) }
            guard !tasks.isEmpty else { return nil }
            return HistoryTaskDaySection(date: section.date, snapshot: section.snapshot, tasks: tasks)
        }
    }

    private func moveHistoryPeriod(by value: Int) {
        selectedDate = selectedRange.moving(selectedDate, by: value, calendar: calendar)
    }

    private func moveHistoryToToday() {
        selectedDate = dayBoundary.day(containing: .now, calendar: calendar)
    }

    private func openGlobalHistoryItem(_ item: HistoryCalendarItem) {
        selectedDate = calendar.startOfDay(for: item.startedAt)
        selectedRange = .day
        selectedMode = .calendar
        searchText = ""
    }

    private func toggleCheckbox(_ task: DayHistoryTaskSummary) {
        guard !task.todos.isEmpty,
              task.todos.allSatisfy({ $0.measurement == .checkbox }) else { return }
        let shouldComplete = !task.todos.allSatisfy(\.isCompleted)
        task.todos.forEach { $0.setManuallyCompleted(shouldComplete) }
        guard modelContext.saveReporting(.historyUpdate) else { return }
        let linkedTodoIDs = task.todos.filter {
            !$0.isArchived && !$0.isDeleted && $0.externalTaskLink?.completionChanges?.isEmpty == false
        }.map(\.id)
        if !linkedTodoIDs.isEmpty {
            ConnectorUserActionCenter.taskCompletionCommitted(todoIDs: linkedTodoIDs, modelContext: modelContext)
        }
    }

    private func area(withID id: UUID) -> Area? {
        areas.first { $0.id == id }
    }

    private func presentManualFlow(for todo: Todo) {
        manualFlowRequest = HistoryManualFlowRequest(
            todo: todo,
            startedAt: defaultManualFlowStart(on: todo.scheduledDate ?? selectedDate)
        )
    }

    private func presentHistoryRecord(at startedAt: Date) {
        editorWindows.open(.history(startedAt: startedAt, context: HistoryRecordContext(selectedMode)),
                           using: openWindow)
    }

    private func toggleHistoryRecord() {
        presentHistoryRecord(at: defaultManualFlowStart(on: selectedDate))
    }

    private func defaultManualFlowStart(on date: Date) -> Date {
        if calendar.isDateInToday(date) {
            return Date().addingTimeInterval(-25 * 60)
        }
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: date) ?? date
    }
}

private struct HistoryManualFlowRequest: Identifiable {
    let id = UUID()
    let todo: Todo
    let startedAt: Date
}

#Preview {
    DayHistoryView()
        .environmentObject(ActiveFlowStore())
        .environmentObject(MacEditorWindows())
        .modelContainer(for: [Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self], inMemory: true)
}

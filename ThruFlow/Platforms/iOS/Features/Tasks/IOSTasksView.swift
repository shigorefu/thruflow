import Combine
import Observation
import SwiftData
import SwiftUI

struct IOSTasksView: View {
    @Environment(\.calendar) private var calendar
    @Environment(\.appDayBoundary) private var dayBoundary
    @Environment(\.modelContext) private var modelContext
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var isVisible = true

    @State private var observesRecords = false
    @Bindable var presentation: IOSTasksPresentationState
    @State private var loadFailed = false
    @State private var revealsInitialRows = false
    @State private var hasMountedComposer = false
    @State private var editorMode: IOSTaskEditorMode?
    @State private var backlogMode: IOSBacklogMode?
    @State private var pendingBacklogMode: IOSBacklogMode?
    @State private var showsBacklogMenu = false
    @State private var searchText = ""
    @State private var isSearchPresented = false
    @State private var showsComposer = false
    @State private var composerID = UUID()
    @State private var backlogMoveError: String?
    @State private var wallClockRevision = Date.now

    private var logicalDay: Date { dayBoundary.day(containing: wallClockRevision, calendar: calendar) }

    private var logicalDayRequest: IOSTasksLogicalDayRequest {
        IOSTasksLogicalDayRequest(isVisible: isVisible, calendar: calendar,
                                 dayBoundaryHour: dayBoundary.hour, wallClockRevision: wallClockRevision)
    }

    private var calendarBuilder: TaskCalendarBuilder { TaskCalendarBuilder(calendar: calendar) }
    private var rescheduleService: TaskRescheduleService {
        TaskRescheduleService(calendar: calendar, dayBoundary: dayBoundary)
    }
    private var searchBuilder: DatabaseSearchBuilder { DatabaseSearchBuilder(calendar: calendar) }
    private var todos: [Todo] { presentation.records?.todos ?? [] }
    private var areas: [Area] { presentation.records?.areas ?? [] }
    private var projects: [Project] { presentation.records?.projects ?? [] }
    private var hasCurrentRecords: Bool {
        guard let revision = presentation.records?.revision else { return false }
        return revision.persistenceRevision == presentation.persistenceRevision
            && revision.calendar == calendar && revision.dayBoundaryHour == dayBoundary.hour
            && revision.logicalDay == logicalDay
    }

    private var usesPersistentComposer: Bool { horizontalSizeClass == .regular }

    private var isComposerVisible: Bool { usesPersistentComposer || showsComposer }

    private var isSearching: Bool {
        DatabaseSearchQuery(text: searchText).isActive
    }

    private var searchSections: [DatabaseTaskSearchSection] {
        searchBuilder.taskSections(
            query: searchText,
            todos: todos,
            filter: presentation.filter
        )
    }

    private var activeAreas: [Area] {
        areas.filter { !$0.isArchived }
    }

    private var visibleDates: [Date] {
        calendarBuilder.dates(for: presentation.range, anchoredAt: presentation.selectedDate)
    }

    private var taskSearchQuery: DatabaseSearchQuery {
        DatabaseSearchQuery(text: searchText)
    }

    var body: some View {
        content(snapshot: presentation.records?.snapshot)
    }

    private func content(snapshot: TaskCalendarSnapshot?) -> some View {
        VStack(spacing: 0) {
            if !isSearching {
                controls(snapshot: snapshot)
                Divider()
            }
            if let snapshot {
                if isSearching {
                    IOSTaskSearchResults(
                        searchText: searchText,
                        sections: searchSections,
                        onEditTodo: { editorMode = .edit($0) }
                    )
                } else {
                    taskContent(snapshot: snapshot)
                        .productContentFade(on: presentation.range)
                        .iosPeriodSwipeNavigation(pageID: selectedPeriodPageID) { offset in
                            navigatePeriod(by: offset)
                        }
                }
            } else if loadFailed {
                ContentUnavailableView(
                    String(localized: "データを読み込めませんでした。"),
                    systemImage: "exclamationmark.triangle"
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                FeatureLoadingIndicator()
            }
        }
        .background {
            if isVisible, observesRecords {
                IOSTaskCalendarQuery(now: wallClockRevision,
                                     persistenceRevision: presentation.persistenceRevision,
                                     cachedRecords: presentation.records) { result in
                    switch result {
                    case .success(let records):
                        if presentation.records == nil { revealsInitialRows = true }
                        if presentation.records?.revision != records.revision {
                            presentation.records = records
                        }
                        if loadFailed { loadFailed = false }
                    case .failure(let error):
                        loadFailed = true
                        PersistenceIssueCenter.shared.log(error, operation: .dataLoad)
                    }
                }
            }
        }
        .background {
            Rectangle()
                .fill(.background)
                .ignoresSafeArea()
        }
        .iosCenteredNavigationTitle(String(localized: "タスク"))
        .iosToolbarSearch(
            text: $searchText,
            isPresented: $isSearchPresented,
            prompt: String(localized: "検索")
        )
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                ZStack(alignment: .topTrailing) {
                    Button {
                        showsBacklogMenu.toggle()
                    } label: {
                        IOSMoreMenuLabel()
                    }
                    .accessibilityLabel(String(localized: "その他"))
                    .accessibilityValue("\(backlogCount(in: snapshot))")
                    .disabled(snapshot == nil)

                    IOSNotificationBadge(count: backlogCount(in: snapshot))
                        .allowsHitTesting(false)
                }
                .frame(width: 44, height: 44)
                .popover(isPresented: $showsBacklogMenu, arrowEdge: .top) {
                    if let snapshot {
                        backlogMenuContent(snapshot: snapshot)
                            .presentationCompactAdaptation(.popover)
                            .onDisappear(perform: presentPendingBacklog)
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if hasMountedComposer || isComposerVisible {
                taskComposer
                    .id(composerID)
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
                    .background(.background)
                    .frame(height: isComposerVisible ? nil : 0)
                    .opacity(isComposerVisible ? 1 : 0)
                    .allowsHitTesting(isComposerVisible)
                    .accessibilityHidden(!isComposerVisible)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if !isComposerVisible {
                addTaskButton
            }
        }
        .sheet(item: $editorMode) { mode in
            NavigationStack {
                IOSTaskEditorView(mode: mode, areas: activeAreas)
            }
        }
        .sheet(item: $backlogMode) { mode in
            NavigationStack {
                if let snapshot {
                    IOSBacklogView(
                        mode: mode,
                        todos: mode == .overdue
                            ? snapshot.backlog.overdue
                            : snapshot.backlog.unscheduled,
                        edit: { todo in
                            backlogMode = nil
                            editorMode = .edit(todo)
                        }
                    )
                }
            }
        }
        .alert(
            String(localized: "移動できません"),
            isPresented: Binding(
                get: { backlogMoveError != nil },
                set: { if !$0 { backlogMoveError = nil } }
            )
        ) {
            Button(String(localized: "OK"), role: .cancel) {
                backlogMoveError = nil
            }
        } message: {
            Text(backlogMoveError ?? "")
        }
        .task(id: isVisible) {
            guard isVisible else {
                revealsInitialRows = false
                return
            }
            if !presentation.didAlignInitialSelection {
                alignInitialSelectionWithCurrentAppDay()
                presentation.didAlignInitialSelection = true
            }
            wallClockRevision = .now
            await Task.yield()
            guard !Task.isCancelled else { return }
            observesRecords = true
        }
        .task(id: isVisible ? requiredTodoMaterializationID : nil) {
            let request = requiredTodoMaterializationID
            guard isVisible, hasCurrentRecords, request != presentation.lastMaterializationID else { return }
            if !presentation.hasPerformedInitialMaterialization {
                await Task.yield()
                guard !Task.isCancelled else { return }
                if ensureRequiredTodos(reconcilesDuplicates: true) {
                    presentation.hasPerformedInitialMaterialization = true
                    presentation.lastMaterializationID = request
                }
                return
            }
            do {
                try await Task.sleep(for: .milliseconds(180))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            if ensureRequiredTodos(reconcilesDuplicates: false) {
                presentation.lastMaterializationID = request
            }
        }
        .onChange(of: isComposerVisible, initial: true) { _, isPresented in
            if isPresented { hasMountedComposer = true }
        }
        .onChange(of: selectedPeriodPageID) { _, _ in revealsInitialRows = false }
        .onChange(of: presentation.range) { _, _ in revealsInitialRows = false }
        .onChange(of: presentation.filter) { _, _ in revealsInitialRows = false }
        .onChange(of: isSearching) { _, _ in revealsInitialRows = false }
        .onChange(of: horizontalSizeClass) { _, _ in
            // Folding restores + without discarding the mounted draft.
            showsComposer = false
        }
        .task(id: logicalDayRequest) {
            guard isVisible else { return }
            while !Task.isCancelled {
                let deadline = AppRefreshSchedule.nextLogicalDay(after: .now, calendar: calendar, dayBoundary: dayBoundary)
                do { try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow))) }
                catch { return }
                guard isVisible, !Task.isCancelled else { return }
                wallClockRevision = .now
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemClockDidChange)
            .merge(with: NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange))) { _ in
                guard isVisible else { return }
                wallClockRevision = .now
        }
    }

    private var taskComposer: some View {
        IOSTaskComposer(
            areas: activeAreas,
            suggestionTodos: todos,
            autofocusOnAppear: !usesPersistentComposer,
            isPresented: isComposerVisible,
            allowsSubmission: presentation.records != nil,
            onClose: composerCloseAction
        )
    }

    private var composerCloseAction: (() -> Void)? {
        guard !usesPersistentComposer else { return nil }
        return { dismissComposer() }
    }

    private var addTaskButton: some View {
        Button(action: presentComposer) {
            Image(systemName: "plus")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .background(Color.accentColor, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .padding(.trailing, 16)
        .padding(.bottom, 14)
        .transition(.scale(scale: 0.85).combined(with: .opacity))
        .accessibilityLabel(String(localized: "タスクを追加"))
    }

    private func presentComposer() {
        withAnimation(.snappy(duration: 0.28)) {
            showsComposer = true
        }
    }

    private func dismissComposer() {
        withAnimation(.snappy(duration: 0.24)) {
            showsComposer = false
            composerID = UUID()
        }
    }

    private func navigatePeriod(by offset: Int) {
        let date = calendarBuilder.advancedDate(
            from: presentation.selectedDate,
            range: presentation.range,
            area: offset
        )
        presentation.selectedDate = calendar.startOfDay(for: date)
    }

    private var selectedPeriodPageID: Date {
        switch presentation.range {
        case .oneDay:
            calendar.startOfDay(for: presentation.selectedDate)
        case .sevenDays:
            calendar.dateInterval(of: .weekOfYear, for: presentation.selectedDate)?.start
                ?? calendar.startOfDay(for: presentation.selectedDate)
        case .month:
            calendar.dateInterval(of: .month, for: presentation.selectedDate)?.start
                ?? calendar.startOfDay(for: presentation.selectedDate)
        }
    }

    private func backlogMenuContent(snapshot: TaskCalendarSnapshot) -> some View {
        VStack(spacing: 4) {
            backlogMenuButton(
                String(localized: "やり残し"),
                count: snapshot.backlog.overdue.count,
                systemImage: "exclamationmark.circle",
                mode: .overdue
            )
            backlogMenuButton(
                String(localized: "日付なし"),
                count: snapshot.backlog.unscheduled.count,
                systemImage: "tray",
                mode: .unscheduled
            )
        }
        .padding(8)
        .frame(width: 200)
    }

    private func backlogMenuButton(
        _ title: String,
        count: Int,
        systemImage: String,
        mode: IOSBacklogMode
    ) -> some View {
        Button {
            pendingBacklogMode = mode
            showsBacklogMenu = false
        } label: {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .foregroundStyle(.tint)
                    .frame(width: 22)
                Text(title)
                Text("\(count)")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.secondary.opacity(0.16), in: Capsule())
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func presentPendingBacklog() {
        guard let mode = pendingBacklogMode else { return }
        pendingBacklogMode = nil

        Task { @MainActor in
            await Task.yield()
            backlogMode = mode
        }
    }

    private func controls(snapshot: TaskCalendarSnapshot?) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Menu {
                    Picker(String(localized: "フィルター"), selection: $presentation.filter) {
                        ForEach(TaskCalendarFilter.allCases) { value in
                            Text(value.displayName).tag(value)
                        }
                    }
                } label: {
                    Image(
                        systemName: presentation.filter == .all
                            ? "line.3.horizontal.decrease"
                            : "line.3.horizontal.decrease.circle.fill"
                    )
                    .frame(width: 30, height: 30)
                }
                .accessibilityLabel(String(localized: "フィルター"))
                .accessibilityValue(presentation.filter.displayName)

                Spacer(minLength: 0)

                Picker(String(localized: "表示範囲"), selection: $presentation.range) {
                    ForEach(TaskCalendarRange.allCases) { value in
                        Text(value.displayName).tag(value)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 190)

                Spacer(minLength: 0)

                Button(String(localized: "今日")) {
                    presentation.selectedDate = dayBoundary.day(containing: .now, calendar: calendar)
                }
                .buttonStyle(.borderedProminent)
            }

            if presentation.range == .oneDay {
                IOSWeekDateStrip(
                    selectedDate: $presentation.selectedDate,
                    snapshot: snapshot,
                    filter: presentation.filter,
                    searchQuery: taskSearchQuery
                )
            } else if presentation.range == .sevenDays {
                IOSWeekCardStrip(
                    selectedDate: $presentation.selectedDate,
                    snapshot: snapshot,
                    filter: presentation.filter,
                    searchQuery: taskSearchQuery
                )
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private func taskContent(snapshot: TaskCalendarSnapshot) -> some View {
        switch presentation.range {
        case .oneDay:
            groupedList(
                for: presentation.selectedDate,
                todos: todos(on: presentation.selectedDate, in: snapshot),
                snapshot: snapshot
            )
        case .sevenDays:
            weekList(anchorDate: presentation.selectedDate, snapshot: snapshot)
        case .month:
            ScrollView {
                VStack(spacing: 14) {
                    IOSTaskMonthCalendar(
                        selectedDate: $presentation.selectedDate,
                        snapshot: snapshot,
                        filter: presentation.filter,
                        searchQuery: taskSearchQuery
                    )

                    IOSTaskDaySection(
                        date: presentation.selectedDate,
                        todos: todos(on: presentation.selectedDate, in: snapshot),
                        revealsInitialRows: revealsInitialRows,
                        onEditTodo: { editorMode = .edit($0) }
                    )
                }
                .padding(12)
            }
        }
    }

    private func weekList(anchorDate: Date, snapshot: TaskCalendarSnapshot) -> some View {
        let dates = calendarBuilder
            .dates(for: .sevenDays, anchoredAt: anchorDate)
            .compactMap { date -> (Date, [Todo])? in
                let tasks = todos(on: date, in: snapshot)
                return tasks.isEmpty ? nil : (date, tasks)
            }

        return ScrollView {
            LazyVStack(spacing: 14) {
                ForEach(Array(dates.enumerated()), id: \.element.0) { index, entry in
                    IOSTaskDaySection(
                        date: entry.0,
                        todos: entry.1,
                        firstRowIndex: index == 0 ? 0 : 5,
                        revealsInitialRows: revealsInitialRows,
                        onEditTodo: { editorMode = .edit($0) }
                    )
                }

                if dates.isEmpty {
                    ContentUnavailableView(
                        String(localized: "今日の項目はありません"),
                        systemImage: "checkmark.circle"
                    )
                    .frame(maxWidth: .infinity, minHeight: 220)
                }
            }
            .padding(12)
        }
    }

    private func groupedList(
        for date: Date,
        todos: [Todo],
        snapshot: TaskCalendarSnapshot
    ) -> some View {
        let overdueTodos = visibleOverdueTodos(on: date, in: snapshot)

        return ScrollView {
            LazyVStack(spacing: 14) {
                IOSTaskOverdueCard(
                    todos: overdueTodos,
                    revealsInitialRows: revealsInitialRows,
                    onMoveToToday: moveTodosToToday,
                    onEditTodo: { editorMode = .edit($0) }
                )
                IOSTaskDaySection(
                    date: date,
                    todos: todos,
                    suppressesEmptyState: !overdueTodos.isEmpty,
                    firstRowIndex: overdueTodos.count,
                    revealsInitialRows: revealsInitialRows,
                    onEditTodo: { editorMode = .edit($0) }
                )
            }
            .padding(12)
        }
    }

    private func todos(on date: Date, in snapshot: TaskCalendarSnapshot) -> [Todo] {
        snapshot.todos(on: date)
            .filter(presentation.filter.includes)
            .filter(matchesSearch)
            .sorted(by: taskSort)
    }

    private func visibleOverdueTodos(
        on date: Date,
        in snapshot: TaskCalendarSnapshot
    ) -> [Todo] {
        let today = dayBoundary.day(containing: .now, calendar: calendar)
        guard presentation.range == .oneDay,
              calendar.isDate(date, inSameDayAs: today) else {
            return []
        }
        return snapshot.backlog.overdue
            .filter(presentation.filter.includes)
            .filter(matchesSearch)
            .sorted(by: taskSort)
    }

    private func matchesSearch(_ todo: Todo) -> Bool {
        taskSearchQuery.matchesTask(todo)
    }

    private func moveTodosToToday(_ candidates: [Todo]) {
        let today = dayBoundary.day(containing: .now, calendar: calendar)
        let movable = candidates.filter { todo in
            if case .success = rescheduleService.validate(todo, movingTo: today, among: todos) {
                return true
            }
            return false
        }
        guard !movable.isEmpty else { return }

        let firstSortIndex = (todos.map(\.sortIndex).min() ?? 0) - movable.count
        for (offset, todo) in movable.enumerated() {
            todo.reschedule(to: today)
            todo.setSortIndex(firstSortIndex + offset)
        }

        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            backlogMoveError = String(localized: "タスクを今日へ移動できませんでした。")
        }
    }

    private var requiredTodoMaterializationID: IOSRequiredTodoMaterializationID {
        IOSRequiredTodoMaterializationID(
            isVisible: isVisible,
            hasRecords: hasCurrentRecords,
            recordsRevision: presentation.records?.revision,
            rangeRawValue: presentation.range.rawValue,
            visibleDates: visibleDates.map { calendar.startOfDay(for: $0) },
            habitRevisions: activeAreas
                .filter { $0.type == .habit }
                .map {
                    IOSHabitMaterializationRevision(
                        id: $0.id,
                        updatedAt: $0.updatedAt,
                        isArchived: $0.isArchived
                    )
                },
            projectRevisions: projects.map {
                IOSProjectMaterializationRevision(
                    id: $0.id, updatedAt: $0.updatedAt, completedAt: $0.completedAt,
                    areaUpdatedAt: $0.area?.updatedAt, areaArchivedAt: $0.area?.archivedAt
                )
            }.sorted { $0.id.uuidString < $1.id.uuidString },
            calendar: calendar,
            dayBoundaryHour: dayBoundary.hour,
            logicalDay: logicalDay
        )
    }

    private func backlogCount(in snapshot: TaskCalendarSnapshot?) -> Int {
        guard let snapshot else { return 0 }
        return snapshot.backlog.overdue.count + snapshot.backlog.unscheduled.count
    }

    @discardableResult
    private func ensureRequiredTodos(
        now: Date = .now,
        reconcilesDuplicates: Bool
    ) -> Bool {
        if DefaultAreas.existingTaskInbox(in: areas) == nil {
            modelContext.insert(DefaultAreas.makeTaskInbox())
        }

        let today = dayBoundary.day(containing: now, calendar: calendar)
        let dates = visibleDates
            .filter { $0 >= today }
            .filter { presentation.range != .month || calendarBuilder.isDate($0, inMonthContaining: presentation.selectedDate) }
            .sorted()

        do {
            _ = try HabitTodoMaterializer(
                calendar: calendar,
                dayBoundary: dayBoundary
            ).materialize(
                areas: activeAreas,
                dates: dates,
                modelContext: modelContext,
                now: now,
                knownTodos: todos,
                knownTodosAreComplete: true,
                reconcilesDuplicates: reconcilesDuplicates
            )
            if modelContext.hasChanges { try modelContext.save() }
            return true
        } catch {
            modelContext.rollback()
            PersistenceIssueCenter.shared.report(error, operation: .habitMaterialization)
            return false
        }
    }

    private func alignInitialSelectionWithCurrentAppDay(now: Date = .now) {
        let calendarToday = calendar.startOfDay(for: now)
        guard calendar.isDate(presentation.selectedDate, inSameDayAs: calendarToday) else { return }
        presentation.selectedDate = dayBoundary.day(containing: now, calendar: calendar)
    }

    private func taskSort(_ lhs: Todo, _ rhs: Todo) -> Bool {
        if lhs.isCompleted != rhs.isCompleted { return !lhs.isCompleted }
        if lhs.priority != rhs.priority { return priorityRank(lhs.priority) < priorityRank(rhs.priority) }
        return lhs.sortIndex < rhs.sortIndex
    }

    private func priorityRank(_ priority: TodoPriority) -> Int {
        switch priority {
        case .high: 0
        case .medium: 1
        case .low: 2
        }
    }
}

fileprivate struct IOSRequiredTodoMaterializationID: Hashable {
    let isVisible: Bool
    let hasRecords: Bool
    let recordsRevision: IOSTaskCalendarRevision?
    let rangeRawValue: String
    let visibleDates: [Date]
    let habitRevisions: [IOSHabitMaterializationRevision]
    let projectRevisions: [IOSProjectMaterializationRevision]
    let calendar: Calendar
    let dayBoundaryHour: Int
    let logicalDay: Date
}

fileprivate struct IOSHabitMaterializationRevision: Hashable {
    let id: UUID
    let updatedAt: Date
    let isArchived: Bool
}

fileprivate struct IOSProjectMaterializationRevision: Hashable {
    let id: UUID
    let updatedAt: Date
    let completedAt: Date?
    let areaUpdatedAt: Date?
    let areaArchivedAt: Date?
}

@MainActor @Observable
final class IOSTasksPresentationState {
    var records: IOSTaskCalendarRecords?
    var persistenceRevision = 0
    var selectedDate = Calendar.current.startOfDay(for: .now)
    var range = TaskCalendarRange.oneDay
    var filter = TaskCalendarFilter.all
    var hasPerformedInitialMaterialization = false
    var didAlignInitialSelection = false
    fileprivate var lastMaterializationID: IOSRequiredTodoMaterializationID?

    init() {}
}

private struct IOSTasksLogicalDayRequest: Hashable {
    let isVisible: Bool
    let calendar: Calendar
    let dayBoundaryHour: Int
    let wallClockRevision: Date
}

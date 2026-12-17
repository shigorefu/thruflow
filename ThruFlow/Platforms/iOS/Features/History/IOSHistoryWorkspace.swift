#if os(iOS)
import Combine
import SwiftData
import SwiftUI
import UIKit

struct IOSHistoryWorkspace: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appDayBoundary) private var dayBoundary
    @Environment(\.calendar) private var calendar

    private let isVisible: Bool
    @Binding private var selectedDate: Date
    @State private var observesRecords = false
    @State private var calendarReferenceDate = Date.now
    @State private var recordsCache: [IOSHistoryRecords] = []
    @State private var presentationCache: [IOSHistoryPresentation] = []
    @State private var failedRequest: IOSHistoryRequest?
    @State private var indicatorWindow: IOSHistoryIndicatorWindow?
    @State private var indicators: IOSHistoryIndicators?
    @State private var pendingSwipe: PendingSwipe?
    @State private var range = HistoryCalendarRange.day
    @State private var selectedMode = DayHistoryMode.calendar
    @State private var visibleKinds = Set(HistoryCalendarItemKind.allCases)
    @State private var visibleTaskTypes = Set(AreaType.allCases)
    @State private var visibleAreaTypes = Set(AreaType.allCases)
    @State private var selectedItem: HistoryCalendarItem?
    @State private var selectedSeries: HistoryCalendarSeriesBlock?
    @State private var recordDraft: RecordDraft?
    @State private var coveredCalendarItems: [HistoryCalendarItem]?
    @State private var searchText = ""

    private struct PendingSwipe {
        let source: IOSHistoryPresentation
        let destination: Date
        let mode: DayHistoryMode
        let range: HistoryCalendarRange
    }

    private struct RecordDraft: Identifiable {
        let id = UUID()
        let startedAt: Date
        let context: HistoryRecordContext
    }

    init(isVisible: Bool = true, selectedDate: Binding<Date>) {
        self.isVisible = isVisible
        _selectedDate = selectedDate
    }

    private var isSearching: Bool {
        DatabaseSearchQuery(text: searchText).isActive
    }

    private var selectedInterval: DateInterval {
        range.interval(containing: selectedDate, calendar: calendar, dayBoundary: dayBoundary)
    }

    private var request: IOSHistoryRequest {
        IOSHistoryRequest(interval: isSearching ? nil : selectedInterval, calendar: calendar)
    }

    private var reportInput: HistoryReportInput {
        HistoryReportInput(interval: selectedInterval, calendar: calendar,
                           dayBoundaryHour: dayBoundary.hour, searchText: searchText)
    }

    private func presentationKey(for records: IOSHistoryRecords) -> IOSHistoryPresentationKey {
        IOSHistoryPresentationKey(
            input: reportInput,
            revision: records.revision,
            referenceDate: selectedMode == .calendar && HistoryCalendarRefreshPolicy.needsReferenceDate(
                breaks: records.breaks, interval: isSearching ? nil : selectedInterval
            ) ? calendarReferenceDate : nil,
            includesCalendar: selectedMode == .calendar || (!isSearching && range == .month),
            includesAggregates: selectedMode != .calendar
        )
    }

    private var clockPresentation: IOSHistoryPresentation? {
        guard let records = recordsCache.first(where: { $0.request == request }) else { return nil }
        let key = presentationKey(for: records)
        return presentationCache.first { $0.key.matchesContent(of: key) }
    }

    private var nextCalendarRefresh: Date? {
        guard isVisible, selectedMode == .calendar, !isSearching else { return nil }
        var items = clockPresentation?.calendarItems ?? []
        if range == .month {
            let day = HistoryCalendarRange.day.interval(containing: selectedDate, calendar: calendar, dayBoundary: dayBoundary)
            items = items.filter { $0.startedAt < day.end && $0.endedAt > day.start }
        }
        return HistoryCalendarRefreshPolicy.nextRefresh(items: items, visibleKinds: visibleKinds, after: calendarReferenceDate)
    }

    private var runsCalendarClock: Bool { nextCalendarRefresh != nil }

    var body: some View {
        let records = recordsCache.first { $0.request == request }
        let key = records.map(presentationKey)
        let exactPresentation = presentationCache.first { $0.key == key }
        // Keep the same calendar mounted while its updated records are projected.
        let previousCalendar = selectedMode == .calendar && !isSearching ? key.flatMap { requested in
            presentationCache.first {
                $0.key.input == requested.input && $0.key.includesCalendar && !$0.key.includesAggregates
            }
        } : nil
        let presentation = exactPresentation ?? key.flatMap { requested in
            presentationCache.first { $0.key.matchesContent(of: requested) }
        } ?? previousCalendar
        // Keep the outgoing page mounted until the scoped query and projection
        // finish. It cannot open a record belonging to the previous date.
        let outgoing = pendingSwipe.flatMap { swipe in
            swipe.destination == selectedDate && swipe.range == range && swipe.mode == selectedMode
                && !isSearching && failedRequest != request ? swipe.source : nil
        }
        let liveItems = visibleCalendarItems(presentation?.calendarItems ?? [])
        let calendarItems = coveredCalendarItems ?? liveItems
        VStack(spacing: 0) {
            if !isSearching {
                calendarToolbar(items: calendarItems)
                Divider()
            }
            if let displayed = presentation ?? outgoing {
                Group {
                    if isSearching {
                        globalSearchContent(presentation: displayed)
                    } else {
                        historyContent(
                            presentation: displayed,
                            items: presentation == nil ? visibleCalendarItems(displayed.calendarItems) : calendarItems
                        )
                            .allowsHitTesting(coveredCalendarItems == nil && presentation != nil)
                            .productContentFade(on: selectedMode.rawValue + ":" + range.rawValue)
                            .iosPeriodSwipeNavigation(
                                pageID: displayed.key.input.interval.start,
                                isEnabled: allowsContentPeriodSwipe
                            ) { offset in
                                guard let destination = periodDate(by: offset) else { return }
                                pendingSwipe = PendingSwipe(
                                    source: displayed, destination: destination, mode: selectedMode, range: range
                                )
                                selectedDate = destination
                            }
                    }
                }
                .transition(reduceMotion ? .identity : .asymmetric(insertion: .opacity, removal: .identity))
            } else if failedRequest == request {
                ContentUnavailableView(
                    String(localized: "データを読み込めませんでした。"),
                    systemImage: "exclamationmark.triangle"
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                FeatureLoadingIndicator()
                    .transition(.identity)
            }
        }
        .onChange(of: presentation?.key.input.interval) { _, interval in
            if interval != nil, pendingSwipe != nil { pendingSwipe = nil }
        }
        .background {
            if isVisible, observesRecords {
                let requested = request
                IOSHistoryRecordsQuery(request: requested) { result in
                    guard isVisible, requested == request else { return }
                    switch result {
                    case .success(let records):
                        if recordsCache.first(where: { $0.request == records.request })?.revision != records.revision {
                            recordsCache.removeAll { $0.request == records.request }
                            recordsCache.insert(records, at: 0)
                        }
                        if recordsCache.count > 3 { recordsCache.removeLast() }
                        failedRequest = nil
                    case .failure(let error):
                        pendingSwipe = nil
                        failedRequest = request
                        PersistenceIssueCenter.shared.log(error, operation: .dataLoad)
                    }
                }
                .id(requested)
                if exactPresentation == nil, let records, let key {
                    IOSHistoryProjection(key: key, records: records) { presentation in
                        guard isVisible, presentation.key == presentationKey(for: records),
                              recordsCache.first(where: { $0.request == request })?.revision == presentation.key.revision else { return }
                        let recordsChanged = previousCalendar.map { previous in
                            !previous.calendarItems.elementsEqual(presentation.calendarItems) { $0.id == $1.id }
                        } ?? false
                        withAnimation(recordsChanged && !reduceMotion ? .historyCalendarRecord : nil) {
                            presentationCache.removeAll { $0.key == presentation.key }
                            presentationCache.insert(presentation, at: 0)
                            if presentationCache.count > 4 { presentationCache.removeLast() }
                        }
                    }
                }
                if !isSearching, let indicatorRequest {
                    let types = selectedIndicatorTypes
                    IOSHistoryIndicatorQuery(request: indicatorRequest, visibleAreaTypes: types) { colors in
                        guard isVisible, indicatorRequest == self.indicatorRequest, types == selectedIndicatorTypes else { return }
                        indicators = IOSHistoryIndicators(request: indicatorRequest, visibleAreaTypes: types, colors: colors)
                    }
                    .id(indicatorRequest)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            Color(uiColor: .systemBackground)
                .ignoresSafeArea(edges: .bottom)
        }
        .iosSearchNavigationTitle(String(localized: "履歴"), text: $searchText)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                modeMenu
            }

            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    toggleHistoryRecord()
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel(String(localized: "記録を追加"))
            }
        }
        .onChange(of: selectedItem != nil || selectedSeries != nil || recordDraft != nil) { _, presented in
            guard presented, selectedMode == .calendar, !isSearching else { return }
            // Keep the visible record bounds until the native presentation finishes dismissing.
            coveredCalendarItems = liveItems.map { $0.presentationSnapshot() }
        }
        .sheet(item: $selectedItem, onDismiss: uncoverCalendar) { item in
            IOSHistoryItemDetail(item: item)
                .presentationDetents(item.kind == .flow ? [.large] : [.medium])
        }
        .sheet(item: $selectedSeries, onDismiss: uncoverCalendar) { block in
            let selectedIDs = Set(block.items.map(\.id))
            IOSHistorySeriesTimelineSheet(items: liveItems.filter { selectedIDs.contains($0.id) })
                .presentationDetents([.large])
        }
        .sheet(item: $recordDraft, onDismiss: uncoverCalendar) { draft in
            HistoryTaskRecordForm(
                startedAt: draft.startedAt,
                context: draft.context,
                onDismiss: { recordDraft = nil }
            )
        }
        .task(id: isVisible) {
            guard isVisible else {
                pendingSwipe = nil
                observesRecords = false
                return
            }
            await Task.yield()
            guard !Task.isCancelled else { return }
            observesRecords = true
        }
        .task(id: runsCalendarClock) {
            guard runsCalendarClock else { return }
            while !Task.isCancelled, let deadline = nextCalendarRefresh {
                do { try await Task.sleep(for: .seconds(max(0.01, deadline.timeIntervalSinceNow))) }
                catch { return }
                guard !Task.isCancelled, isVisible else { return }
                calendarReferenceDate = .now
            }
        }
        .onChange(of: isVisible, initial: true) { _, visible in
            if visible { calendarReferenceDate = .now }
        }
        .onChange(of: runsCalendarClock) { _, running in
            if running { calendarReferenceDate = .now }
        }
        .onChange(of: reportInput) { _, _ in
            if isVisible { calendarReferenceDate = .now }
        }
        .onChange(of: selectedMode) { _, _ in
            if isVisible { calendarReferenceDate = .now }
        }
        .onChange(of: selectedDate) { _, _ in
            if isVisible, selectedMode == .calendar { calendarReferenceDate = .now }
        }
        .onChange(of: visibleKinds) { old, new in
            if isVisible, selectedMode == .calendar, !old.contains(.rest), new.contains(.rest) {
                calendarReferenceDate = .now
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemClockDidChange)
            .merge(with: NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange))
            .receive(on: RunLoop.main)) { _ in
                if isVisible { calendarReferenceDate = .now }
        }
        .onChange(of: isSearching) { _, searching in
            if !searching {
                recordsCache.removeAll { $0.request.interval == nil }
                presentationCache.removeAll { $0.key.input.isSearching }
            }
        }
    }

    private var indicatorRequest: IOSHistoryRequest? {
        guard let indicatorWindow, indicatorWindow.range == range,
              indicatorWindow.calendar == calendar,
              indicatorWindow.interval.start <= calendar.startOfDay(for: selectedDate),
              indicatorWindow.interval.end > calendar.startOfDay(for: selectedDate) else { return nil }
        return IOSHistoryRequest(interval: indicatorWindow.interval, calendar: calendar)
    }

    private var indicatorColors: IOSHistoryActivityColorIndex {
        if let indicators, indicators.request == indicatorRequest,
           indicators.visibleAreaTypes == selectedIndicatorTypes { return indicators.colors }
        return IOSHistoryActivityColorIndex(sessions: [], visibleAreaTypes: selectedIndicatorTypes, calendar: calendar)
    }

    private func updateIndicatorWindow(_ interval: DateInterval) {
        indicatorWindow = IOSHistoryIndicatorWindow(interval: interval, range: range, calendar: calendar)
    }

    @ViewBuilder
    private func historyContent(presentation: IOSHistoryPresentation, items: [HistoryCalendarItem]) -> some View {
        switch selectedMode {
        case .calendar:
            switch range {
            case .day:
                IOSHistoryChronologicalTimeline(
                    items: items,
                    gapInterval: presentation.key.input.interval,
                    onSelect: { selectedItem = $0 }
                )
            case .week:
                IOSHistorySeriesWeekTimeline(
                    interval: selectedInterval,
                    items: items,
                    onSelectSeries: { selectedSeries = $0 },
                    onAddRecord: presentHistoryRecord
                )
            case .month:
                IOSHistoryMonthView(
                    selectedDate: $selectedDate,
                    interval: selectedInterval,
                    items: items,
                    onNavigatePeriod: navigatePeriod,
                    onSelect: { selectedItem = $0 }
                )
            }
        case .tasks:
            if let report = presentation.report {
                IOSHistoryTaskSummaryList(report: report, searchText: searchText, visibleTypes: visibleTaskTypes)
            }
        case .areas:
            if let report = presentation.report {
                IOSHistoryAreaSummaryList(report: report, searchText: searchText, visibleTypes: visibleAreaTypes)
            }
        }
    }

    private func visibleCalendarItems(_ items: [HistoryCalendarItem]) -> [HistoryCalendarItem] {
        items.filter { visibleKinds.contains($0.kind) }
            .filter(matchesSelectedType)
    }

    @ViewBuilder
    private func globalSearchContent(presentation: IOSHistoryPresentation) -> some View {
        switch selectedMode {
        case .calendar:
            IOSHistoryGlobalSearchList(
                items: presentation.calendarItems.filter { visibleKinds.contains($0.kind) },
                searchText: searchText,
                selection: $selectedItem
            )
        case .tasks:
            if let report = presentation.report {
                IOSHistoryTaskSummaryList(report: report, searchText: "", visibleTypes: visibleTaskTypes)
            }
        case .areas:
            if let report = presentation.report {
                IOSHistoryAreaSummaryList(report: report, searchText: "", visibleTypes: visibleAreaTypes)
            }
        }
    }

    private func matchesSelectedType(_ item: HistoryCalendarItem) -> Bool {
        guard item.kind == .flow else { return selectedMode == .calendar }
        switch selectedMode {
        case .calendar:
            return true
        case .tasks:
            return visibleTaskTypes.contains(item.areaType)
        case .areas:
            return visibleAreaTypes.contains(item.areaType)
        }
    }

    private var modeMenu: some View {
        Menu {
            ForEach(DayHistoryMode.allCases) { mode in
                Button {
                    selectedMode = mode
                } label: {
                    if selectedMode == mode {
                        Label(mode.displayName, systemImage: "checkmark").labelStyle(.titleAndIcon)
                    } else {
                        Text(mode.displayName)
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(selectedMode.displayName)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
            }
        }
        .accessibilityLabel(String(localized: "履歴表示"))
    }

    private func calendarToolbar(items: [HistoryCalendarItem]) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                contextualFilterMenu

                Spacer(minLength: 0)

                Picker(String(localized: "期間"), selection: $range) {
                    ForEach(HistoryCalendarRange.allCases) { value in
                        Text(value.displayName).tag(value)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 190)

                Spacer(minLength: 0)

                Button(String(localized: "今日")) {
                    selectedDate = dayBoundary.day(containing: .now, calendar: calendar)
                }
                .buttonStyle(.borderedProminent)
            }

            switch range {
            case .day:
                IOSHistoryDayStrip(
                    selectedDate: $selectedDate,
                    activityIndex: indicatorColors,
                    onWindowChange: updateIndicatorWindow
                )
            case .week:
                IOSHistoryWeekStrip(
                    selectedDate: $selectedDate,
                    activityIndex: indicatorColors,
                    onWindowChange: updateIndicatorWindow
                )
            case .month:
                if selectedMode != .calendar {
                    IOSHistoryMonthGrid(
                        interval: selectedInterval,
                        items: items,
                        selectedDate: $selectedDate
                    )
                    .iosHorizontalPeriodSwipe { offset in
                        navigatePeriod(by: offset)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var contextualFilterMenu: some View {
        switch selectedMode {
        case .calendar:
            historyVisibilityMenu
        case .tasks:
            IOSHistoryAggregateFilterMenu(
                visibleTypes: $visibleTaskTypes,
                neutralLabel: String(localized: "タスク")
            )
        case .areas:
            IOSHistoryAggregateFilterMenu(
                visibleTypes: $visibleAreaTypes,
                neutralLabel: String(localized: "通常")
            )
        }
    }

    private var selectedIndicatorTypes: Set<AreaType>? {
        switch selectedMode {
        case .calendar:
            nil
        case .tasks:
            visibleTaskTypes
        case .areas:
            visibleAreaTypes
        }
    }

    private var historyVisibilityMenu: some View {
        Menu {
            Toggle(String(localized: "集中記録"), isOn: visibilityBinding(for: .flow))
            Toggle(String(localized: "休憩"), isOn: visibilityBinding(for: .rest))
        } label: {
            Image(
                systemName: visibleKinds.count == HistoryCalendarItemKind.allCases.count
                    ? "line.3.horizontal.decrease"
                    : "line.3.horizontal.decrease.circle.fill"
            )
            .frame(width: 30, height: 30)
        }
        .accessibilityLabel(String(localized: "フィルター"))
    }

    private func visibilityBinding(for kind: HistoryCalendarItemKind) -> Binding<Bool> {
        Binding(
            get: { visibleKinds.contains(kind) },
            set: { isVisible in
                if isVisible {
                    visibleKinds.insert(kind)
                } else {
                    visibleKinds.remove(kind)
                }
            }
        )
    }

    private var defaultTaskRecordStart: Date {
        if calendar.isDateInToday(selectedDate) {
            return Date.now.addingTimeInterval(-25 * 60)
        }
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: selectedDate) ?? selectedDate
    }

    private func uncoverCalendar() {
        withAnimation(reduceMotion ? nil : .historyCalendarRecord) {
            coveredCalendarItems = nil
        }
    }

    private func presentHistoryRecord(at startedAt: Date) {
        recordDraft = RecordDraft(startedAt: startedAt, context: HistoryRecordContext(selectedMode))
    }

    private func toggleHistoryRecord() {
        if recordDraft != nil {
            recordDraft = nil
        } else {
            presentHistoryRecord(at: defaultTaskRecordStart)
        }
    }

    private var allowsContentPeriodSwipe: Bool {
        switch range {
        case .day:
            true
        case .week:
            selectedMode != .calendar
        case .month:
            selectedMode != .calendar
        }
    }

    private func navigatePeriod(by offset: Int) {
        if let destination = periodDate(by: offset) { selectedDate = destination }
    }

    private func periodDate(by offset: Int) -> Date? {
        let component: Calendar.Component
        switch range {
        case .day:
            component = .day
        case .week:
            component = .weekOfYear
        case .month:
            component = .month
        }
        return calendar.date(byAdding: component, value: offset, to: selectedDate)
            .map { calendar.startOfDay(for: $0) }
    }

}
#endif

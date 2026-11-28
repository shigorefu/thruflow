import Combine
import CoreData
import SwiftData
import SwiftUI

struct IOSStatisticsView: View {
    @Environment(\.appDayBoundary) private var dayBoundary
    @Environment(\.calendar) private var calendar
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @Binding private var cache: StatisticsPresentationCache
    @Binding private var filter: StatisticsPeriodFilter
    let isVisible: Bool
    let onOpenHistoryDate: (Date) -> Void

    @State private var didScrollToScreenshotCard = false
    @State private var reportWidth: CGFloat = 0
    @State private var anchorDateDraft = Date.now
    @State private var customStartDraft = Date.now
    @State private var customEndDraft = Date.now
    @State private var searchText: String
    @State private var searchDebounceDeadline: ContinuousClock.Instant?
    @State private var trendMode: StatisticsQualityMode = .flow
    @State private var dotsMode: StatisticsMode = .flow
    @State private var distributionDimension: StatisticsDistributionDimension = .task
    @State private var persistenceRevision = 0
    @State private var wallClockRevision = Date.now
    @State private var requestedCards: Set<StatisticsCardKind> = []
    @State private var cardRequest: StatisticsCardRequest?
    @State private var cardRequestID: IOSStatisticsPeriodRefreshID?
    @State private var failedRequest: IOSStatisticsPeriodRefreshID?
    @State private var partialCards: IOSStatisticsPartialCards?
    @State private var loadsAreas = false
    @State private var areas: [Area] = []
    @State private var selectedContributionDay: IOSStatisticsContributionDay?
    @State private var isAnchorPickerPresented = false
    @State private var isCustomRangePresented = false
    @State private var isExportPresented = false
    @State private var exportContent: StatisticsCSVContent = .all
    @State private var exportStartDate = Date.now
    @State private var exportEndDate = Date.now
    @State private var exportAreaIDs: Set<UUID> = []
    @State private var exportQuery = ""
    @State private var exportShareURL: URL?
    @State private var preparedExportConfiguration: IOSStatisticsExportConfiguration?
    @State private var isPreparingExport = false

    init(
        isVisible: Bool = true,
        cache: Binding<StatisticsPresentationCache>,
        selection: Binding<StatisticsPeriodFilter>,
        onOpenHistoryDate: @escaping (Date) -> Void = { _ in }
    ) {
        self.isVisible = isVisible
        _cache = cache
        _filter = selection
        _searchText = State(initialValue: selection.wrappedValue.query)
        self.onOpenHistoryDate = onOpenHistoryDate
    }

    private static let projectionEntities: Set<String> = [
        "FlowSession", "FlowSegment", "FlowBreak", "Todo", "Direction", "Project"
    ]

    private var presentationActive: Bool { isVisible && scenePhase == .active }

    private var demandedCards: Set<StatisticsCardKind> {
        switch ScreenshotMode.initialScreen() {
        case .statisticsTrend, .statisticsBreakdown, .statisticsDots:
            Set(StatisticsCardKind.allCases)
        default:
            requestedCards
        }
    }

    private var activeAreas: [Area] {
        areas
            .filter { !$0.isArchived }
            .sorted {
                if $0.sortIndex != $1.sortIndex {
                    return $0.sortIndex < $1.sortIndex
                }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
    }

    private var selectedPeriod: StatisticsPeriod { filter.period }
    private var anchorDate: Date { filter.anchorDate }
    private var customStartDate: Date? { filter.customStartDate }
    private var customEndDate: Date? { filter.customEndDate }

    private var retainedCards: StatisticsPresentationCards? {
        guard let partialCards, partialCards.request.filter == filter,
              partialCards.request.calendar == calendar,
              partialCards.request.dayBoundaryHour == dayBoundary.hour else { return nil }
        return partialCards.value
    }

    private var currentSnapshot: StatisticsPeriodSnapshot? {
        cache.snapshot(for: filter, calendar: calendar, dayBoundary: dayBoundary)
    }

    private var periodBounds: StatisticsPeriodBounds {
        StatisticsPeriodBuilder(
            calendar: calendar,
            dayBoundary: dayBoundary
        ).bounds(for: filter)
    }

    private var usesCustomRange: Bool {
        filter.usesCustomRange
    }

    private var displayedDayCount: Int {
        max(
            1,
            calendar.dateComponents(
                [.day],
                from: periodBounds.currentStart,
                to: periodBounds.currentEnd
            ).day ?? 1
        )
    }

    private var presentationPeriod: StatisticsPeriod {
        guard usesCustomRange else { return selectedPeriod }
        if displayedDayCount <= 7 { return .week }
        if displayedDayCount <= 62 { return .month }
        return .year
    }

    private var today: Date {
        dayBoundary.day(containing: .now, calendar: calendar)
    }

    private var exportFilter: StatisticsPeriodFilter {
        StatisticsPeriodFilter(
            period: .month,
            anchorDate: exportStartDate,
            customStartDate: exportStartDate,
            customEndDate: exportEndDate,
            areaIDs: exportAreaIDs,
            query: exportQuery
        )
    }

    private var exportConfiguration: IOSStatisticsExportConfiguration {
        IOSStatisticsExportConfiguration(content: exportContent, filter: exportFilter)
    }

    var body: some View {
        if #available(iOS 26.0, *) {
            statisticsScreen.searchToolbarBehavior(.minimize)
        } else {
            statisticsScreen
        }
    }

    private var statisticsScreen: some View {
        let request = refreshID
        let cards = retainedCards
            ?? currentSnapshot.map { StatisticsPresentationCards(snapshot: $0) }
            ?? StatisticsPresentationCards()
        let screenshotAnchor: String? = switch ScreenshotMode.initialScreen() {
        case .statisticsTrend: "screenshot-statistics-trend"
        case .statisticsDots: "screenshot-statistics-dots"
        case .statisticsBreakdown: "screenshot-statistics-breakdown"
        default: nil
        }
        let canScrollToScreenshotCard = isVisible && screenshotAnchor != nil
            && cards.days != nil && cards.summary != nil
            && cards.trend != nil && cards.distribution != nil && cards.habits != nil
            && cards.estimateAccuracy != nil && cards.dailyFocus != nil
        return ScrollViewReader { proxy in
            statisticsContent(cards: cards, request: request)
                .task(id: canScrollToScreenshotCard) {
                    guard canScrollToScreenshotCard, let screenshotAnchor, !didScrollToScreenshotCard else { return }
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    proxy.scrollTo(screenshotAnchor, anchor: .top)
                    didScrollToScreenshotCard = true
                }
        }
        .background {
            if presentationActive, loadsAreas {
                IOSStatisticsAreaQuery { areas = $0 }
            }
        }
        .background(Color.primary.opacity(0.025).ignoresSafeArea())
        .iosCenteredNavigationTitle(String(localized: "統計"))
        .searchable(text: $searchText, placement: .toolbar, prompt: Text(String(localized: "検索")))
        .onChange(of: searchText) { _, query in
            guard query != filter.query else { return }
            searchDebounceDeadline = ContinuousClock().now + .milliseconds(250)
            filter.query = query
        }
        .toolbar { statisticsToolbar }
        .sheet(isPresented: $isAnchorPickerPresented) {
            IOSStatisticsAnchorSheet(
                date: $anchorDateDraft,
                maximumDate: today,
                onApply: applyAnchorDate
            )
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $isCustomRangePresented) {
            IOSStatisticsCustomRangeSheet(
                startDate: $customStartDraft,
                endDate: $customEndDraft,
                maximumDate: today,
                onApply: applyCustomRange
            )
            .presentationDetents([.medium])
        }
        .sheet(isPresented: $isExportPresented) {
            IOSStatisticsExportSheet(
                exportContent: $exportContent,
                exportStartDate: $exportStartDate,
                exportEndDate: $exportEndDate,
                exportAreaIDs: $exportAreaIDs,
                exportQuery: $exportQuery,
                maximumDate: today,
                activeAreas: activeAreas,
                exportConfiguration: exportConfiguration,
                exportShareURL: preparedExportConfiguration == exportConfiguration ? exportShareURL : nil,
                isPreparingExport: isPreparingExport,
                onClose: { isExportPresented = false },
                onPrepareExport: prepareExportShareURL
            )
            .presentationDetents([.medium, .large])
        }
        .sheet(item: $selectedContributionDay) { day in
            IOSStatisticsDaySheet(day: day) {
                selectedContributionDay = nil
                DispatchQueue.main.async {
                    onOpenHistoryDate(day.date)
                }
            }
            .presentationDetents([.height(260)])
        }
        .task(id: IOSStatisticsCardLoadID(request: request, cards: demandedCards)) {
            await refreshStatisticsCache()
        }
        .task(id: logicalDayRequest) {
            guard presentationActive else { return }
            while !Task.isCancelled {
                let deadline = AppRefreshSchedule.nextLogicalDay(after: .now, calendar: calendar, dayBoundary: dayBoundary)
                do { try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow))) }
                catch { return }
                guard presentationActive, !Task.isCancelled else { return }
                persistenceRevision &+= 1
            }
        }
        .task(id: presentationActive) {
            guard presentationActive else { return }
            await Task.yield()
            guard !Task.isCancelled else { return }
            loadsAreas = true
        }
        .onChange(of: presentationActive) { _, visible in
            if visible {
                persistenceRevision &+= 1
            } else {
                searchDebounceDeadline = nil
                failedRequest = nil
                cancelCardRequest()
            }
        }
        .onDisappear { cancelCardRequest() }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemClockDidChange)
            .merge(with: NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange))) { _ in
            guard presentationActive else { return }
            wallClockRevision = .now
            persistenceRevision &+= 1
        }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave).receive(on: RunLoop.main)) { notification in
            if presentationActive, PersistenceChangeScope.affects(notification, entities: Self.projectionEntities, container: modelContext.container) {
                persistenceRevision &+= 1
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSPersistentStoreRemoteChange).receive(on: RunLoop.main)) { _ in
            if presentationActive { persistenceRevision &+= 1 }
        }
    }

    private func statisticsContent(
        cards: StatisticsPresentationCards,
        request: IOSStatisticsPeriodRefreshID
    ) -> some View {
        let cardID = StatisticsCardPresentationID(
            filter: filter,
            calendar: calendar,
            dayBoundary: dayBoundary,
            isVisible: presentationActive
        )
        let failed = failedRequest == request
        let compact = reportWidth >= 650 && dynamicTypeSize <= .large
        let analysis = IOSStatisticsAnalysisCards(
            cards: cards,
            id: cardID,
            showsLoading: !failed,
            periodTitle: periodTitle,
            today: today,
            presentationPeriod: presentationPeriod,
            marksOutsideMonth: selectedPeriod == .month && !usesCustomRange,
            usesCustomRange: usesCustomRange,
            compact: compact,
            availableWidth: reportWidth,
            trendMode: $trendMode,
            distributionDimension: $distributionDimension,
            dotsMode: $dotsMode,
            onSelectDay: { selectedContributionDay = $0 }
        )
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: compact ? 6 : 16) {
                IOSStatisticsPeriodNavigationCard(
                    selection: selectedPeriodBinding,
                    usesCustomRange: usesCustomRange,
                    periodTitle: periodTitle,
                    canMoveToNextPeriod: canMoveToNextPeriod,
                    compact: compact,
                    onCustomRange: {
                        prepareCustomRangeDraft()
                        isCustomRangePresented = true
                    },
                    onAnchorPicker: {
                        anchorDateDraft = anchorDate
                        isAnchorPickerPresented = true
                    },
                    onToday: moveToToday,
                    onMovePeriod: movePeriod
                )

                analysis.overview
                    .onAppear { requestedCards.insert(.summary) }
                    .onDisappear { requestedCards.remove(.summary) }
                IOSStatisticsDailyDistributionLayout(compact: compact) {
                    analysis.dailyFocus
                    analysis.distribution
                }
                .onAppear { requestedCards.formUnion([.dailyFocus, .distribution]) }
                .onDisappear { requestedCards.subtract([.dailyFocus, .distribution]) }
                analysis.trend
                    .onAppear { requestedCards.insert(.trend) }
                    .onDisappear { requestedCards.remove(.trend) }
                analysis.dots
                    .onAppear { requestedCards.insert(.days) }
                    .onDisappear { requestedCards.remove(.days) }
                analysis.bottomMetrics
                    .onAppear { requestedCards.formUnion([.habits, .estimateAccuracy]) }
                    .onDisappear { requestedCards.subtract([.habits, .estimateAccuracy]) }

                if failed && currentSnapshot == nil {
                    ContentUnavailableView(
                        String(localized: "データを読み込めませんでした。"),
                        systemImage: "exclamationmark.triangle"
                    )
                    .frame(maxWidth: .infinity)
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { reportWidth = $0 }
            .padding(.horizontal, 16)
            .padding(.vertical, compact ? 4 : 12)
            .frame(maxWidth: 1_000)
            .frame(maxWidth: .infinity)
        }
    }

    @ToolbarContentBuilder
    private var statisticsToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            HStack(spacing: 8) {
                Button {
                    prepareExportDraft()
                    isExportPresented = true
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel(String(localized: "CSVを書き出す"))

                StatisticsAreaSelectionMenu(
                    selectedAreaIDs: $filter.areaIDs,
                    areas: activeAreas
                )
            }
            .fixedSize()
        }
    }

    private var selectedPeriodBinding: Binding<StatisticsPeriod?> {
        Binding(
            get: { usesCustomRange ? nil : selectedPeriod },
            set: { period in
                guard let period else { return }
                selectPeriod(period)
            }
        )
    }

    private var periodTitle: String {
        if usesCustomRange {
            let finalDay = calendar.date(
                byAdding: .day,
                value: -1,
                to: periodBounds.currentEnd
            ) ?? periodBounds.currentStart
            let start = periodBounds.currentStart.formatted(
                .dateTime.locale(locale).year().month(.abbreviated).day()
            )
            let end = finalDay.formatted(
                .dateTime.locale(locale).year().month(.abbreviated).day()
            )
            return start == end ? start : "\(start) – \(end)"
        }

        switch selectedPeriod {
        case .week:
            let periodFinalDay = calendar.date(
                byAdding: .day,
                value: -1,
                to: periodBounds.currentEnd
            ) ?? periodBounds.currentStart
            let finalDay = min(periodFinalDay, today)
            let start = periodBounds.currentStart.formatted(
                .dateTime.locale(locale).month(.abbreviated).day()
            )
            let end = finalDay.formatted(
                .dateTime.locale(locale).month(.abbreviated).day()
            )
            return "\(start) – \(end)"
        case .month:
            return periodBounds.currentStart.formatted(
                .dateTime.locale(locale).year().month(.wide)
            )
        case .year:
            return periodBounds.currentStart.formatted(.dateTime.locale(locale).year())
        }
    }

    private var refreshID: IOSStatisticsPeriodRefreshID {
        IOSStatisticsPeriodRefreshID(
            isVisible: presentationActive,
            filter: filter,
            persistenceRevision: persistenceRevision,
            calendar: calendar,
            dayBoundaryHour: dayBoundary.hour
        )
    }

    private func cancelCardRequest() {
        let obsolete = cardRequest
        cardRequest = nil
        cardRequestID = nil
        Task { await obsolete?.cancel() }
    }

    private var logicalDayRequest: IOSStatisticsLogicalDayRequest {
        IOSStatisticsLogicalDayRequest(isVisible: presentationActive, calendar: calendar,
                                      dayBoundaryHour: dayBoundary.hour, wallClockRevision: wallClockRevision)
    }

    @MainActor
    private func refreshStatisticsCache() async {
        guard presentationActive, !Task.isCancelled, !demandedCards.isEmpty else { return }
        let request = refreshID
        let requestedFilter = filter
        let requestedCalendar = calendar
        let requestedBoundary = dayBoundary

        do {
            if currentSnapshot == nil {
                await Task.yield()
                guard !Task.isCancelled else { return }
            }
            if let searchDebounceDeadline {
                try await Task.sleep(until: searchDebounceDeadline, clock: .continuous)
            }
            guard !Task.isCancelled, request == refreshID else { return }

            if cardRequestID != request || cardRequest == nil {
                await cardRequest?.cancel()
                guard !Task.isCancelled, request == refreshID else { return }
                cardRequest = StatisticsCardRequest(
                    modelContainer: modelContext.container, filter: requestedFilter,
                    calendar: requestedCalendar, dayBoundary: requestedBoundary
                )
                cardRequestID = request
            }
            guard let cardRequest else { return }
            let updates = cardRequest.updates(requestedCards: demandedCards)
            for try await update in updates {
                guard !Task.isCancelled, request == refreshID else { return }
                switch update {
                case .report(let projection):
                    cache.store(projection, calendar: requestedCalendar, dayBoundary: requestedBoundary)
                    partialCards = nil
                    failedRequest = nil
                default:
                    var cards = retainedCards
                        ?? currentSnapshot.map { StatisticsPresentationCards(snapshot: $0) } ?? StatisticsPresentationCards()
                    cards.apply(update)
                    partialCards = IOSStatisticsPartialCards(request: request, value: cards)
                    failedRequest = nil
                }
            }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, request == refreshID else { return }
            failedRequest = request
            PersistenceIssueCenter.shared.log(error, operation: .dataLoad)
        }
    }

    private func movePeriod(by value: Int) {
        guard value <= 0 || canMoveToNextPeriod else { return }
        if let customStartDate, let customEndDate {
            let start = calendar.startOfDay(for: min(customStartDate, customEndDate))
            let end = calendar.startOfDay(for: max(customStartDate, customEndDate))
            let dayCount = max(
                1,
                (calendar.dateComponents([.day], from: start, to: end).day ?? 0) + 1
            )
            let offset = value * dayCount
            filter.customStartDate = calendar.date(
                byAdding: .day,
                value: offset,
                to: start
            ) ?? start
            filter.customEndDate = calendar.date(
                byAdding: .day,
                value: offset,
                to: end
            ) ?? end
            filter.anchorDate = filter.customStartDate ?? anchorDate
        } else {
            filter.anchorDate = selectedPeriod.offset(anchorDate, by: value, calendar: calendar)
        }
    }

    private func moveToToday() {
        let today = dayBoundary.day(containing: .now, calendar: calendar)
        if let customStartDate, let customEndDate {
            let start = calendar.startOfDay(for: min(customStartDate, customEndDate))
            let end = calendar.startOfDay(for: max(customStartDate, customEndDate))
            let distance = calendar.dateComponents([.day], from: start, to: end).day ?? 0
            filter.customEndDate = today
            filter.customStartDate = calendar.date(
                byAdding: .day,
                value: -distance,
                to: today
            ) ?? today
        }
        filter.anchorDate = today
    }

    private func selectPeriod(_ period: StatisticsPeriod) {
        if period == .year,
           calendar.component(.year, from: anchorDate) > calendar.component(.year, from: .now) {
            filter.anchorDate = dayBoundary.day(containing: .now, calendar: calendar)
        }
        filter.customStartDate = nil
        filter.customEndDate = nil
        filter.period = period
    }

    private var canMoveToNextPeriod: Bool {
        if let customStartDate, let customEndDate {
            let start = calendar.startOfDay(for: min(customStartDate, customEndDate))
            let end = calendar.startOfDay(for: max(customStartDate, customEndDate))
            let dayCount = max(
                1,
                (calendar.dateComponents([.day], from: start, to: end).day ?? 0) + 1
            )
            let nextEnd = calendar.date(byAdding: .day, value: dayCount, to: end) ?? end
            return nextEnd <= today
        }
        let nextStart = selectedPeriod.offset(
            periodBounds.currentStart,
            by: 1,
            calendar: calendar
        )
        return nextStart <= today
    }

    private func applyAnchorDate() {
        filter.customStartDate = nil
        filter.customEndDate = nil
        filter.anchorDate = StatisticsPeriodBuilder(
            calendar: calendar,
            dayBoundary: dayBoundary
        ).anchorDate(forCalendarSelection: anchorDateDraft, maximumDate: today)
        isAnchorPickerPresented = false
    }

    private func prepareCustomRangeDraft() {
        if let customStartDate, let customEndDate {
            customStartDraft = min(customStartDate, today)
            customEndDraft = min(customEndDate, today)
            return
        }
        customStartDraft = min(periodBounds.currentStart, today)
        customEndDraft = min(calendar.date(
            byAdding: .day,
            value: -1,
            to: periodBounds.currentEnd
        ) ?? periodBounds.currentStart, today)
    }

    private func applyCustomRange() {
        let requestedEnd = calendar.startOfDay(for: max(customStartDraft, customEndDraft))
        let end = min(requestedEnd, today)
        let start = min(
            calendar.startOfDay(for: min(customStartDraft, customEndDraft)),
            end
        )
        filter.customStartDate = start
        filter.customEndDate = end
        filter.anchorDate = start
        isCustomRangePresented = false
    }

    private func prepareExportDraft() {
        exportContent = .all
        exportStartDate = min(periodBounds.currentStart, today)
        exportEndDate = min(calendar.date(
            byAdding: .day,
            value: -1,
            to: periodBounds.currentEnd
        ) ?? periodBounds.currentStart, today)
        exportAreaIDs = filter.areaIDs
        exportQuery = filter.query
        exportShareURL = nil
        preparedExportConfiguration = nil
        isPreparingExport = false
    }

    @MainActor
    private func prepareExportShareURL(
        for configuration: IOSStatisticsExportConfiguration
    ) async {
        isPreparingExport = true
        exportShareURL = nil
        preparedExportConfiguration = nil

        let projection: StatisticsPeriodSnapshot
        let loader = StatisticsProjectionActor(modelContainer: modelContext.container)
        do {
            projection = try await loader.load(
                filter: configuration.filter, calendar: calendar, dayBoundary: dayBoundary
            )
        } catch {
            guard !Task.isCancelled, configuration == exportConfiguration else { return }
            PersistenceIssueCenter.shared.report(error, operation: .export)
            isPreparingExport = false
            return
        }

        guard !Task.isCancelled, configuration == exportConfiguration else { return }
        let exportCalendar = calendar
        let filename = exportFilename(for: projection, content: configuration.content)
        let result: URL?
        do {
            result = try await Task.detached(priority: .utility) {
                let csv = StatisticsCSVExporter().export(
                    rows: projection.csvRows,
                    content: configuration.content,
                    calendar: exportCalendar
                )
                return try IOSStatisticsCSVTemporaryFileWriter().write(
                    csv: csv,
                    filename: filename
                )
            }.value
        } catch {
            PersistenceIssueCenter.shared.report(error, operation: .export)
            result = nil
        }

        guard !Task.isCancelled, configuration == exportConfiguration else { return }
        exportShareURL = result
        preparedExportConfiguration = result == nil ? nil : configuration
        isPreparingExport = false
    }

    private func exportFilename(
        for projection: StatisticsPeriodSnapshot,
        content: StatisticsCSVContent
    ) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        let prefix = content == .all
            ? "thruflow-statistics"
            : "thruflow-statistics-\(content.rawValue)"
        let start = formatter.string(from: projection.bounds.currentStart)
        let finalDay = calendar.date(
            byAdding: .day,
            value: -1,
            to: projection.bounds.currentEnd
        ) ?? projection.bounds.currentStart
        let end = formatter.string(from: finalDay)
        return "\(prefix)-\(start)-\(end).csv"
    }
}

private struct IOSStatisticsPartialCards {
    let request: IOSStatisticsPeriodRefreshID
    let value: StatisticsPresentationCards
}

private struct IOSStatisticsPeriodRefreshID: Hashable {
    let isVisible: Bool
    let filter: StatisticsPeriodFilter
    let persistenceRevision: Int
    let calendar: Calendar
    let dayBoundaryHour: Int
}

private struct IOSStatisticsCardLoadID: Equatable {
    let request: IOSStatisticsPeriodRefreshID
    let cards: Set<StatisticsCardKind>
}

private struct IOSStatisticsLogicalDayRequest: Hashable {
    let isVisible: Bool
    let calendar: Calendar
    let dayBoundaryHour: Int
    let wallClockRevision: Date
}

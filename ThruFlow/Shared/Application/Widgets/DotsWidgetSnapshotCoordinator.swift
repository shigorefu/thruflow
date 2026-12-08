#if os(iOS) || os(macOS)
import Foundation
import SwiftData
import WidgetKit

/// Process lifetime, independent of scene count, navigation and foreground entry.
/// Unknown remote/Area changes and calendar/boundary remaps intentionally wait
/// for the next launch bootstrap; they never cause another broad history read.
@MainActor
final class DotsWidgetSnapshotCoordinator {
    static let shared = DotsWidgetSnapshotCoordinator()

    private var container: ModelContainer?
    private var calendar = Calendar.current
    private var dayBoundary = AppDayBoundary.midnight
    private var snapshot: DotsWidgetSnapshot?
    private var index: [String: Set<Date>] = [:]
    private var pending: Set<Date> = []
    private var bootstrapChanges: [[String: Set<Date>]] = []
    private var captured: [String: Set<Date>] = [:]
    private var observers: [NSObjectProtocol] = []
    private var work: Task<Void, Never>?
    private var dayWork: Task<Void, Never>?
    private var generation = 0
    private var bootstrapping = false
    private let delay: Duration
    private let publish: @MainActor (DotsWidgetSnapshot) -> Void
    private let loadPrevious: @MainActor () -> DotsWidgetSnapshot?
    private let load: @MainActor (ModelContainer, Date, Calendar, AppDayBoundary, Set<Date>?) async throws -> DotsWidgetProjection

    init(
        delay: Duration = .seconds(60),
        loadPrevious: @escaping @MainActor () -> DotsWidgetSnapshot? = { ProductWidgetSnapshotStore().loadDots() },
        load: @escaping @MainActor (ModelContainer, Date, Calendar, AppDayBoundary, Set<Date>?) async throws -> DotsWidgetProjection = {
            try await ProductWidgetProjectionActor.loadDots(container: $0, now: $1, calendar: $2,
                dayBoundary: $3, days: $4)
        },
        publish: @escaping @MainActor (DotsWidgetSnapshot) -> Void = { snapshot in
            ProductWidgetSnapshotStore().saveDots(snapshot)
            WidgetCenter.shared.reloadTimelines(ofKind: ProductWidgetSnapshotStore.dotsWidgetKind)
        }
    ) {
        self.delay = delay
        self.publish = publish
        self.loadPrevious = loadPrevious
        self.load = load
    }

    /// Explicit teardown for isolated test owners; the shared owner lives until exit.
    func stop() {
        generation &+= 1
        work?.cancel()
        dayWork?.cancel()
        work = nil
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
    }

    func start(container: ModelContainer, calendar: Calendar, dayBoundary: AppDayBoundary, now: Date = .now) {
        guard self.container == nil else {
            advanceDay(now: now)
            return
        }
        self.container = container
        // AppSettings supplies an autoupdating calendar; freeze its launch identity
        // so a timezone remap cannot mix new logical dates with the cached index.
        var launchCalendar = Calendar(identifier: calendar.identifier)
        launchCalendar.timeZone = calendar.timeZone
        launchCalendar.locale = calendar.locale
        launchCalendar.firstWeekday = calendar.firstWeekday
        launchCalendar.minimumDaysInFirstWeek = calendar.minimumDaysInFirstWeek
        self.calendar = launchCalendar
        let calendar = launchCalendar
        self.dayBoundary = dayBoundary
        snapshot = loadPrevious()
        let context = container.mainContext
        // These notifications are synchronous on the known mainContext's executor.
        // Never inspect the notification sender or transfer managed objects.
        observers.append(NotificationCenter.default.addObserver(forName: ModelContext.willSave,
            object: context, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let context = self.container?.mainContext else { return }
                    self.captured = self.capture(context)
                }
            })
        observers.append(NotificationCenter.default.addObserver(forName: ModelContext.didSave,
            object: context, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let changes = self.captured
                    self.captured = [:]
                    self.record(changes)
                }
            })
        bootstrapping = true
        let request = generation
        work = Task(priority: .background) { [weak self] in
            do {
                guard let load = self?.load else { return }
                let result = try await load(container, now, calendar, dayBoundary, nil)
                guard let self, self.generation == request, !Task.isCancelled else { return }
                self.snapshot = result.snapshot
                self.index = result.contributionDays
                self.bootstrapping = false
                self.work = nil
                self.publish(result.snapshot)
                let changes = self.bootstrapChanges
                self.bootstrapChanges = []
                for change in changes { self.record(change) }
                self.advanceDay()
                self.scheduleNextDay()
                self.schedule()
            } catch {
                guard let self, self.generation == request, !Task.isCancelled else { return }
                self.bootstrapping = false
                self.work = nil
                // Preserve the last readable snapshot. No second full scan this process.
                PersistenceIssueCenter.shared.log(error, operation: .widgetSnapshot)
            }
        }
    }

    /// Foreground alone does nothing. Only an actual new logical day enters the queue.
    func advanceDay(now: Date = .now) {
        guard container != nil, !bootstrapping, let snapshot else { return }
        let today = dayBoundary.day(containing: now, calendar: calendar)
        guard let lastDay = snapshot.days.last?.date, today > lastDay else { return }
        // A broad clock jump or very long suspended process waits for next launch;
        // never disguise a second full-window read as 180 individual day patches.
        guard let gap = calendar.dateComponents([.day], from: lastDay, to: today).day,
              gap < 180 else { return }
        let empty = emptySnapshot(now: now)
        let previous = Dictionary(uniqueKeysWithValues: snapshot.days.map { ($0.date, $0) })
        let entered = Set(empty.days.map(\.date)).subtracting(previous.keys)
        guard !entered.isEmpty else { return }
        self.snapshot = DotsWidgetSnapshot(generatedAt: now, days: empty.days.map { previous[$0.date] ?? $0 })
        pending.formUnion(entered)
        schedule()
    }

    func didReset(container: ModelContainer, now: Date = .now) {
        guard self.container === container else { return }
        generation &+= 1
        work?.cancel()
        work = nil
        bootstrapping = false
        bootstrapChanges = []
        captured = [:]
        pending = []
        index = [:]
        let empty = emptySnapshot(now: now)
        snapshot = empty
        publish(empty)
        scheduleNextDay()
    }

    private func emptySnapshot(now: Date) -> DotsWidgetSnapshot {
        let result = StatisticsHeatmapBuilder(calendar: calendar, dayBoundary: dayBoundary)
            .build(records: [], filter: StatisticsFilter(range: .days180), now: now)
        return ProductWidgetSnapshotBuilder(calendar: calendar, dayBoundary: dayBoundary)
            .dotsSnapshot(projection: result, now: now)
    }

    private func capture(_ context: ModelContext) -> [String: Set<Date>] {
        var changes: [String: Set<Date>] = [:]
        func day(_ date: Date) -> Date { dayBoundary.day(containing: date, calendar: calendar) }
        func session(_ session: FlowSession) {
            let segments = session.resolvedSegments.filter { !$0.isDeleted }
            let contributes = !session.isDeleted && session.status != .interrupted
            let dates: Set<Date>
            if contributes && segments.isEmpty && session.resolvedActualFocusDurationSeconds > 0 {
                dates = [day(session.startedAt)]
            } else if contributes {
                dates = Set(segments.filter { $0.resolvedFocusSeconds > 0 }.map { day($0.startedAt) })
            } else { dates = [] }
            changes["session:\(session.id)"] = dates
            for segment in session.resolvedSegments {
                changes["segment:\(segment.id)"] = contributes && !segment.isDeleted && segment.resolvedFocusSeconds > 0
                    ? [day(segment.startedAt)] : []
            }
        }
        for model in context.insertedModelsArray + context.changedModelsArray + context.deletedModelsArray {
            if let value = model as? FlowSession { session(value) }
            if let value = model as? FlowSegment {
                if let parent = value.session { session(parent) }
                changes["segment:\(value.id)"] = !value.isDeleted && value.session?.status != .interrupted
                    && value.resolvedFocusSeconds > 0 ? [day(value.startedAt)] : []
            }
        }
        return changes
    }

    private func record(_ changes: [String: Set<Date>]) {
        guard !changes.isEmpty else { return }
        if bootstrapping { bootstrapChanges.append(changes); return }
        advanceDay()
        for (key, dates) in changes {
            pending.formUnion(index[key] ?? [])
            pending.formUnion(dates)
            index[key] = dates.isEmpty ? nil : dates
        }
        if let snapshot { pending.formIntersection(Set(snapshot.days.map(\.date))) }
        schedule()
    }

    private func scheduleNextDay() {
        dayWork?.cancel()
        let next = AppRefreshSchedule.nextLogicalDay(after: .now, calendar: calendar, dayBoundary: dayBoundary)
        dayWork = Task(priority: .background) { [weak self] in
            do {
                try await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow)))
                guard !Task.isCancelled, let self else { return }
                self.advanceDay()
                self.scheduleNextDay()
            } catch { }
        }
    }

    private func schedule() {
        guard work == nil, !bootstrapping, !pending.isEmpty, let container else { return }
        let request = generation
        work = Task(priority: .background) { [weak self] in
            do {
                guard let delay = self?.delay else { return }
                try await Task.sleep(for: delay)
                guard let self, self.generation == request, !Task.isCancelled else { return }
                let days = self.pending
                self.pending = []
                do {
                    let result = try await self.load(container, .now, self.calendar, self.dayBoundary, days)
                    guard self.generation == request, !Task.isCancelled else { return }
                    if var snapshot = self.snapshot {
                        // A save during a read owns the next update; never publish its obsolete day.
                        let replacements = Dictionary(uniqueKeysWithValues: result.snapshot.days
                            .filter { !self.pending.contains($0.date) }.map { ($0.date, $0) })
                        snapshot.days = snapshot.days.map { replacements[$0.date] ?? $0 }
                        snapshot.generatedAt = .now
                        self.snapshot = snapshot
                        let refreshed = days.subtracting(self.pending)
                        for key in Array(self.index.keys) {
                            self.index[key]?.subtract(refreshed)
                            if self.index[key]?.isEmpty == true { self.index[key] = nil }
                        }
                        for (key, dates) in result.contributionDays {
                            self.index[key, default: []].formUnion(dates.intersection(refreshed))
                        }
                        self.publish(snapshot)
                    }
                } catch {
                    if self.generation == request, !Task.isCancelled { self.pending.formUnion(days) }
                    throw error
                }
                self.work = nil
                self.schedule()
            } catch {
                guard let self, self.generation == request, !Task.isCancelled else { return }
                self.work = nil
                PersistenceIssueCenter.shared.log(error, operation: .widgetSnapshot)
                // Retain dirty days; retry on a later relevant save/day event.
            }
        }
    }
}
#endif

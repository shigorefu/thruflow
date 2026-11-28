import Foundation
import SwiftData

nonisolated enum StatisticsCardKind: CaseIterable, Hashable, Sendable {
    case summary, trend, dailyFocus, estimateAccuracy, distribution, habits, days
}

/// A visible report owns one request per data revision. Scrolling requests more
/// cards from the same immutable input instead of fetching the range again.
actor StatisticsCardRequest {
    private let modelContainer: ModelContainer
    private let filter: StatisticsPeriodFilter
    private let calendar: Calendar
    private let dayBoundary: AppDayBoundary
    private var inputTask: Task<StatisticsPeriodBuilder.ReportInput, Error>?
    private var values: [StatisticsCardKind: StatisticsPresentationUpdate] = [:]
    private var cards = StatisticsPresentationCards()
    private var report: StatisticsPeriodSnapshot?
    private var isCancelled = false

    init(modelContainer: ModelContainer, filter: StatisticsPeriodFilter,
         calendar: Calendar, dayBoundary: AppDayBoundary) {
        self.modelContainer = modelContainer
        self.filter = filter
        self.calendar = calendar
        self.dayBoundary = dayBoundary
    }

    nonisolated func updates(requestedCards: Set<StatisticsCardKind>) -> AsyncThrowingStream<StatisticsPresentationUpdate, Error> {
        let (stream, continuation) = AsyncThrowingStream<StatisticsPresentationUpdate, Error>.makeStream()
        let task = Task {
            do {
                try await self.publish(requestedCards, to: continuation)
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    private func publish(_ requested: Set<StatisticsCardKind>,
                         to continuation: AsyncThrowingStream<StatisticsPresentationUpdate, Error>.Continuation) async throws {
        guard !requested.isEmpty else { return }
        guard !isCancelled else { throw CancellationError() }
        let input = try await input()
        guard !isCancelled else { throw CancellationError() }
        let builder = StatisticsPeriodBuilder(calendar: calendar, dayBoundary: dayBoundary)
        for kind in StatisticsCardKind.allCases where requested.contains(kind) {
            try Task.checkCancellation()
            let value: StatisticsPresentationUpdate
            if let cached = values[kind] {
                value = cached
            } else {
                switch kind {
                case .summary: value = .summary(builder.summary(for: input))
                case .trend: value = .trend(builder.trend(for: input))
                case .dailyFocus: value = .dailyFocus(builder.dailyFocus(for: input))
                case .estimateAccuracy: value = .estimateAccuracy(builder.estimateAccuracy(for: input))
                case .distribution: value = .distribution(builder.distribution(for: input))
                case .habits: value = .habits(builder.habits(for: input))
                case .days: value = .days(builder.days(for: input))
                }
                values[kind] = value
                cards.apply(value)
            }
            continuation.yield(value)
        }
        try Task.checkCancellation()
        if let summary = cards.summary, let trend = cards.trend,
           let dailyFocus = cards.dailyFocus, let estimateAccuracy = cards.estimateAccuracy,
           let distribution = cards.distribution, let habits = cards.habits, let days = cards.days {
            if case nil = report {
                // Export explicitly reloads its selected range and builds CSV rows.
                report = builder.makeSnapshot(for: input, summary: summary, trend: trend,
                    distribution: distribution, habits: habits, days: days,
                    dailyFocus: dailyFocus, estimateAccuracy: estimateAccuracy, csvRows: [])
            }
            if let report { continuation.yield(.report(report)) }
        }
    }

    /// Call when the feature hides or its data revision is superseded. Scroll
    /// cancellation alone keeps the bounded input read available to the next card.
    func cancel() {
        isCancelled = true
        inputTask?.cancel()
        inputTask = nil
    }

    private func input() async throws -> StatisticsPeriodBuilder.ReportInput {
        guard !isCancelled else { throw CancellationError() }
        if let inputTask { return try await inputTask.value }
        let container = modelContainer
        let requestedFilter = filter
        let requestedCalendar = calendar
        let requestedBoundary = dayBoundary
        let task = Task.detached(priority: .userInitiated) {
            let reader = StatisticsProjectionActor(modelContainer: container)
            let builder = StatisticsPeriodBuilder(calendar: requestedCalendar, dayBoundary: requestedBoundary)
            return try await reader.periodInput(filter: requestedFilter, calendar: requestedCalendar,
                dayBoundary: requestedBoundary, builder: builder)
        }
        inputTask = task
        do { return try await task.value }
        catch { inputTask = nil; throw error }
    }
}

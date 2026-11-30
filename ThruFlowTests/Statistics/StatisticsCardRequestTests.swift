import Foundation
import SwiftData
import Testing
@testable import ThruFlow

@MainActor
struct StatisticsCardRequestTests {
#if os(macOS)
    @MainActor @Test func chartModesKeepIndependentSelections() {
        let options = MacStatisticsChartOptions()
        options.distributionItemID = "task"
        options.dotsMode = .achievement
        options.trendMode = .area
        #expect(options.distributionItemID == "task")
        options.distributionDimension = .area
        #expect(options.distributionItemID == nil)
        #expect(options.dotsMode == .achievement && options.trendMode == .area)
    }
#endif

    @Test func scrollingCalculatesOnlyDemandedCardsFromOneImmutableInput() async throws {
        let schema = AppModelContainerFactory.schema
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let anchor = Date(timeIntervalSince1970: 1_784_000_000)
        let filter = StatisticsPeriodFilter(period: .month, anchorDate: anchor)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let request = StatisticsCardRequest(modelContainer: container, filter: filter,
            calendar: calendar, dayBoundary: .midnight)
        var first: [StatisticsPresentationUpdate] = []
        for try await update in request.updates(requestedCards: [.summary]) { first.append(update) }
        #expect(first.count == 1)
        guard case .summary(let initial) = first.first else { Issue.record("Expected only summary"); return }
        #expect(initial.summary.totalFocusSeconds == 0)

        // A scroll request must share its captured revision even if a new save
        // arrives. The owning feature replaces the request on that save event.
        let area = Area(name: "Reading", type: .neutral)
        let session = FlowSession(area: area, mode: .twentyFiveFive, phase: .completed, status: .completed,
            startedAt: anchor, plannedEndAt: anchor.addingTimeInterval(1_500), endedAt: anchor.addingTimeInterval(1_500),
            plannedFocusDurationSeconds: 1_500, actualFocusDurationSeconds: 1_500, plannedBreakDurationSeconds: 300)
        container.mainContext.insert(area)
        container.mainContext.insert(session)
        try container.mainContext.save()

        let remaining = Set(StatisticsCardKind.allCases).subtracting([.summary])
        var report: StatisticsPeriodSnapshot?
        var count = 0
        for try await update in request.updates(requestedCards: remaining) {
            count += 1
            if case .report(let value) = update { report = value }
        }
        #expect(count == 7)
        #expect(try #require(report).summary.totalFocusSeconds == 0)
        #expect(try #require(report).csvRows.isEmpty)

        let fresh = StatisticsCardRequest(modelContainer: container, filter: filter,
            calendar: calendar, dayBoundary: .midnight)
        for try await update in fresh.updates(requestedCards: [.summary]) {
            guard case .summary(let summary) = update else { Issue.record("Unrequested card"); continue }
            #expect(summary.summary.totalFocusSeconds == 1_500)
        }
        await request.cancel()
        await fresh.cancel()
    }
    @Test func returningWithPreparedCardsBuildsOnlyTheMissingCardsAndCompletesTheReport() async throws {
        let schema = AppModelContainerFactory.schema
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [config])
        let calendar = Calendar(identifier: .gregorian)
        let filter = StatisticsPeriodFilter()
        let cache = StatisticsPresentationCache()
        let key = StatisticsReportKey(filter: filter, calendar: calendar, dayBoundary: .midnight,
                                      logicalDay: calendar.startOfDay(for: .now), persistenceRevision: 0)
        let first = StatisticsCardRequest(modelContainer: container, filter: filter, calendar: calendar, dayBoundary: .midnight)
        for try await update in first.updates(requestedCards: [.days, .summary]) {
            cache.apply(update, for: key)
        }
        await first.cancel()
        #expect(cache.missing([.summary, .days], for: key).isEmpty)
        let missing = cache.missing(Set(StatisticsCardKind.allCases), for: key)
        #expect(missing.count == 5)
        let prepared = try #require(cache.cards(for: key))
        let next = StatisticsCardRequest(modelContainer: container, filter: filter, calendar: calendar,
                                         dayBoundary: .midnight, preparedCards: prepared)
        var count = 0
        for try await update in next.updates(requestedCards: missing) {
            cache.apply(update, for: key)
            count += 1
        }
        #expect(count == missing.count + 1)
        #expect(cache.snapshot(for: key)?.filter == filter)
        await next.cancel()
    }

    @Test func cancelledRequestCannotRestartWorkAfterFeatureHides() async throws {
        let schema = AppModelContainerFactory.schema
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let request = StatisticsCardRequest(modelContainer: container,
            filter: StatisticsPeriodFilter(), calendar: .current, dayBoundary: .midnight)
        await request.cancel()
        do {
            for try await _ in request.updates(requestedCards: [.summary]) {
                Issue.record("A hidden cancelled request must not publish cards")
            }
            Issue.record("Expected cancellation")
        } catch is CancellationError {
            // A queued update cannot recreate the input task after cancellation.
        }
    }

}

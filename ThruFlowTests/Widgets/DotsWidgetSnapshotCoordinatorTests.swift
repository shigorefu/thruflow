import Foundation
import SwiftData
import Testing
@testable import ThruFlow

@MainActor
struct DotsWidgetSnapshotCoordinatorTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func container() throws -> ModelContainer {
        try ModelContainer(for: AppModelContainerFactory.schema,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Timed out waiting for isolated Dots projection")
    }

    private func flow(_ context: ModelContext, area: Area, start: Date, seconds: Int = 300) -> FlowSession {
        let flow = FlowSession(area: area, mode: .twentyFiveFive, phase: .completed, status: .completed,
            startedAt: start, plannedEndAt: start.addingTimeInterval(1500),
            plannedFocusDurationSeconds: 1500, actualFocusDurationSeconds: seconds,
            plannedBreakDurationSeconds: 300)
        context.insert(flow)
        return flow
    }

    @Test func savesMoveAndDeleteOldParentSegmentsWithoutAnotherFullRead() async throws {
        let container = try container()
        let context = container.mainContext
        let now = Date.now
        let today = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
        let area = Area(name: "Fixture", type: .neutral)
        context.insert(area)
        let parent = flow(context, area: area, start: today.addingTimeInterval(-200 * 86400))
        let segment = FlowSegment(session: parent, area: area, todo: nil,
            startedAt: yesterday.addingTimeInterval(3600), startFocusSeconds: 0)
        segment.close(at: yesterday.addingTimeInterval(4200), totalFocusSeconds: 600)
        context.insert(segment)
        try context.save()
        var publications: [DotsWidgetSnapshot] = []
        var reads: [Set<Date>?] = []
        let owner = DotsWidgetSnapshotCoordinator(delay: .milliseconds(10), loadPrevious: { nil }, load: {
            reads.append($4)
            return try await ProductWidgetProjectionActor.loadDots(container: $0, now: $1,
                calendar: $2, dayBoundary: $3, days: $4)
        }, publish: { publications.append($0) })
        defer { owner.stop() }
        owner.start(container: container, calendar: calendar, dayBoundary: .midnight)
        try await waitUntil { publications.count == 1 }
        #expect(publications.last?.days.first(where: { $0.date == yesterday })?.focusedSeconds == 600)
        // Repeated scene mounting and ordinary foreground entry do not read the store.
        owner.start(container: container, calendar: calendar, dayBoundary: .midnight)
        owner.advanceDay()
        owner.advanceDay(now: calendar.date(byAdding: .day, value: 180, to: today)!)
        owner.advanceDay(now: yesterday)
        #expect(publications.count == 1)
        let empty = flow(context, area: area, start: now, seconds: 0)
        try context.save()
        try await Task.sleep(for: .milliseconds(50))
        #expect(reads.count == 1)
        #expect(empty.resolvedActualFocusDurationSeconds == 0)
        segment.startedAt = today.addingTimeInterval(3600)
        segment.endedAt = today.addingTimeInterval(4200)
        try context.save()
        try await waitUntil { publications.count == 2 }
        #expect(reads.last! == Set([yesterday, today]))
        #expect(publications.last?.days.first(where: { $0.date == yesterday })?.focusedSeconds == 0)
        #expect(publications.last?.days.last?.focusedSeconds == 600)
        context.delete(parent)
        try context.save()
        try await waitUntil { publications.count == 3 }
        #expect(publications.last?.days.last?.focusedSeconds == 0)
        #expect(reads.filter { $0 == nil }.count == 1)
    }

    @Test func logicalDayRollsOnlyNewDayAndLegacyInterruptionRemovesContribution() async throws {
        let container = try container()
        let context = container.mainContext
        let now = Date.now
        let today = calendar.startOfDay(for: now)
        let area = Area(name: "Fixture", type: .neutral)
        context.insert(area)
        let session = flow(context, area: area, start: now)
        try context.save()
        var publications: [DotsWidgetSnapshot] = []
        var reads: [Set<Date>?] = []
        let owner = DotsWidgetSnapshotCoordinator(delay: .milliseconds(10), loadPrevious: { nil }, load: {
            reads.append($4)
            return try await ProductWidgetProjectionActor.loadDots(container: $0, now: $1,
                calendar: $2, dayBoundary: $3, days: $4)
        }, publish: { publications.append($0) })
        defer { owner.stop() }
        owner.start(container: container, calendar: calendar, dayBoundary: .midnight)
        try await waitUntil { publications.count == 1 }
        session.status = .interrupted
        try context.save()
        try await waitUntil { publications.count == 2 }
        #expect(reads.last! == [today])
        #expect(publications.last?.days.last?.focusedSeconds == 0)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        owner.advanceDay(now: tomorrow)
        try await waitUntil { publications.count == 3 }
        #expect(reads.last! == [tomorrow])
        #expect(publications.last?.days.count == 180)
        #expect(publications.last?.days.last?.date == tomorrow)
    }

    @Test func resetRejectsUncancellableBootstrapAndDoesNotRearmFullScan() async throws {
        let container = try container()
        let today = calendar.startOfDay(for: .now)
        var continuation: CheckedContinuation<DotsWidgetProjection, Never>?
        var publications: [DotsWidgetSnapshot] = []
        var reads = 0
        let owner = DotsWidgetSnapshotCoordinator(loadPrevious: { nil }, load: { _, _, _, _, _ in
            reads += 1
            return await withCheckedContinuation { continuation = $0 }
        }, publish: { publications.append($0) })
        defer { owner.stop() }
        owner.start(container: container, calendar: calendar, dayBoundary: .midnight)
        try await waitUntil { continuation != nil }
        owner.didReset(container: container)
        continuation?.resume(returning: DotsWidgetProjection(snapshot: DotsWidgetSnapshot(generatedAt: .now,
            days: [DotsWidgetDaySnapshot(date: today, focusedSeconds: 900, mixedColorHex: "#FF0000")]),
            contributionDays: [:]))
        owner.start(container: container, calendar: calendar, dayBoundary: .midnight)
        try await Task.sleep(for: .milliseconds(50))
        #expect(reads == 1)
        #expect(publications.count == 1)
        #expect(publications.last?.days.count == 180)
        #expect(publications.last?.days.allSatisfy { $0.focusedSeconds == 0 } == true)
    }
    @Test func saveDuringReadKeepsNewDirtyDayAndRollbackDoesNotPublishUncommittedHints() async throws {
        let container = try container()
        let context = container.mainContext
        let area = Area(name: "Fixture", type: .neutral)
        context.insert(area)
        let session = flow(context, area: area, start: .now)
        try context.save()
        var publications: [DotsWidgetSnapshot] = []
        var reads: [Set<Date>?] = []
        var continuation: CheckedContinuation<Void, Never>?
        let owner = DotsWidgetSnapshotCoordinator(delay: .milliseconds(10), loadPrevious: { nil }, load: {
            reads.append($4)
            let result = try await ProductWidgetProjectionActor.loadDots(container: $0, now: $1,
                calendar: $2, dayBoundary: $3, days: $4)
            if reads.count == 2 { await withCheckedContinuation { continuation = $0 } }
            return result
        }, publish: { publications.append($0) })
        defer { owner.stop() }
        owner.start(container: container, calendar: calendar, dayBoundary: .midnight)
        try await waitUntil { publications.count == 1 }
        // A failed/no didSave transaction and a foreign context's save cannot commit hints.
        session.actualFocusDurationSeconds = 450
        NotificationCenter.default.post(name: ModelContext.willSave, object: context)
        context.rollback()
        let foreign = ModelContext(container)
        foreign.insert(Area(name: "Foreign", type: .neutral))
        try foreign.save()
        _ = flow(context, area: area, start: .now, seconds: 0)
        try context.save()
        try await Task.sleep(for: .milliseconds(50))
        #expect(reads.count == 1)
        session.actualFocusDurationSeconds = 600
        try context.save()
        try await waitUntil { continuation != nil }
        session.actualFocusDurationSeconds = 900
        try context.save()
        continuation?.resume()
        try await waitUntil { publications.last?.days.last?.focusedSeconds == 900 }
        #expect(reads.count == 3)
        #expect(publications.allSatisfy { $0.days.last?.focusedSeconds != 600 })
        #expect(reads.filter { $0 == nil }.count == 1)
    }

    @Test func resetCancellationCannotRestoreConsumedDirtyDays() async throws {
        let container = try container()
        let context = container.mainContext
        let area = Area(name: "Fixture", type: .neutral)
        context.insert(area)
        let session = flow(context, area: area, start: .now)
        try context.save()
        var publications: [DotsWidgetSnapshot] = []
        var reads = 0
        var continuation: CheckedContinuation<Void, Error>?
        let owner = DotsWidgetSnapshotCoordinator(delay: .milliseconds(10), loadPrevious: { nil }, load: {
            reads += 1
            if reads == 2 { try await withCheckedThrowingContinuation { continuation = $0 } }
            return try await ProductWidgetProjectionActor.loadDots(container: $0, now: $1,
                calendar: $2, dayBoundary: $3, days: $4)
        }, publish: { publications.append($0) })
        defer { owner.stop() }
        owner.start(container: container, calendar: calendar, dayBoundary: .midnight)
        try await waitUntil { publications.count == 1 }
        session.actualFocusDurationSeconds = 600
        try context.save()
        try await waitUntil { continuation != nil }
        owner.didReset(container: container)
        continuation?.resume(throwing: CancellationError())
        try await Task.sleep(for: .milliseconds(30))
        _ = flow(context, area: area, start: .now, seconds: 0)
        try context.save()
        try await Task.sleep(for: .milliseconds(50))
        #expect(reads == 2)
        #expect(publications.count == 2)
        #expect(publications.last?.days.allSatisfy { $0.focusedSeconds == 0 } == true)
    }

}

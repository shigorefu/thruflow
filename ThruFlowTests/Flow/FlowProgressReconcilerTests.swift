import Foundation
import SwiftData
import Testing
@testable import ThruFlow

@MainActor
struct FlowProgressReconcilerTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let container: ModelContainer

    init() throws {
        let schema = AppModelContainerFactory.schema
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        container = try ModelContainer(for: schema, configurations: [configuration])
    }

    @Test func segmentedHistoryUsesEachSegmentsTaskAndAreaIndependently() throws {
        let context = ModelContext(container)
        let taskArea = Area(name: "Task owner", type: .neutral)
        let segmentArea = Area(name: "Segment context", type: .neutral)
        let parentArea = Area(name: "Parent context", type: .neutral)
        for area in [taskArea, segmentArea, parentArea] { context.insert(area) }
        let task = Todo(title: "Segment task", area: taskArea, measurement: .minutes, plannedAmount: 1)
        let parentTask = Todo(title: "Parent task", area: parentArea, measurement: .minutes,
                              plannedAmount: 1, actualProgress: 10, focusDurationSeconds: 600,
                              status: .completed)
        context.insert(task)
        context.insert(parentTask)
        let session = insertSession(in: context, area: parentArea, todo: parentTask, seconds: 1_500)
        let assigned = insertSegment(in: context, session: session, area: segmentArea, todo: task,
                                     from: 0, through: 90)
        let areaOnly = insertSegment(in: context, session: session, area: parentArea, todo: nil,
                                     from: 90, through: 120)
        session.resolvedSegments = [assigned, areaOnly]
        try context.save()

        try FlowProgressReconciler().reconcile(
            todos: [task, task, parentTask, nil], areas: [taskArea, segmentArea, parentArea],
            modelContext: context, now: start.addingTimeInterval(2_000)
        )

        #expect(task.recordedFocusSeconds == 90)
        #expect(task.actualProgress == 1)
        #expect(task.isCompleted)
        #expect(parentTask.recordedFocusSeconds == 0)
        #expect(parentTask.actualProgress == 0)
        #expect(!parentTask.isCompleted)
        #expect(taskArea.recordedFocusSeconds == 0)
        #expect(segmentArea.recordedFocusSeconds == 90)
        #expect(parentArea.recordedFocusSeconds == 30)
    }

    @Test func onlyEligibleStatusesContributeAndLegacyDurationStillResolves() throws {
        let context = ModelContext(container)
        let area = Area(name: "Work", type: .neutral)
        context.insert(area)
        let task = Todo(title: "Minutes", area: area, measurement: .minutes, plannedAmount: 10)
        let blocks = Todo(title: "Blocks", area: area, measurement: .focusBlocks, plannedAmount: 1)
        context.insert(task)
        context.insert(blocks)
        for (status, seconds) in [(FlowSessionStatus.completed, 60), (.breakTime, 120),
                                  (.awaitingResult, 180), (.active, 600), (.paused, 600),
                                  (.interrupted, 600)] {
            _ = insertSession(in: context, area: area, todo: task, seconds: seconds, status: status)
        }
        let legacy = insertSession(in: context, area: area, todo: task, seconds: 660)
        legacy.actualFocusDurationSeconds = nil
        legacy.accumulatedPauseDurationSeconds = 60
        _ = insertSession(in: context, area: area, todo: blocks, seconds: 1_500)
        try context.save()

        try FlowProgressReconciler().reconcile(todos: [task, blocks], areas: [area], modelContext: context)

        #expect(legacy.resolvedSegments.isEmpty)
        #expect(task.recordedFocusSeconds == 960)
        #expect(task.actualProgress == 16)
        #expect(task.isCompleted)
        #expect(blocks.recordedFocusSeconds == 1_500)
        #expect(blocks.actualProgress == 1)
        #expect(blocks.isCompleted)
        #expect(area.recordedFocusSeconds == 2_460)
    }

    @Test func exclusionsAndUnrelatedSegmentsNeverActivateLegacyFallback() throws {
        let context = ModelContext(container)
        let area = Area(name: "Requested", type: .neutral)
        let otherArea = Area(name: "Other", type: .neutral)
        context.insert(area)
        context.insert(otherArea)
        let task = Todo(title: "Requested", area: area, measurement: .minutes,
                        plannedAmount: 1, actualProgress: 20, focusDurationSeconds: 1_200,
                        status: .completed)
        let other = Todo(title: "Other", area: otherArea, measurement: .minutes)
        context.insert(task)
        context.insert(other)
        let excludedSession = insertSession(in: context, area: area, todo: task, seconds: 1_500)
        let segmented = insertSession(in: context, area: area, todo: task, seconds: 1_500)
        let excludedSegment = insertSegment(in: context, session: segmented, area: area, todo: task,
                                           from: 0, through: 300)
        segmented.resolvedSegments = [excludedSegment]
        let foreignSegments = insertSession(in: context, area: area, todo: task, seconds: 1_500)
        let foreign = insertSegment(in: context, session: foreignSegments, area: otherArea, todo: other,
                                    from: 0, through: 240)
        foreignSegments.resolvedSegments = [foreign]
        area.recordedFocusSeconds = 1_200
        try context.save()

        try FlowProgressReconciler().reconcile(
            todos: [task], areas: [area], modelContext: context,
            excludingSessionIDs: [excludedSession.id], excludingSegmentIDs: [excludedSegment.id]
        )

        #expect(task.recordedFocusSeconds == 0)
        #expect(task.actualProgress == 0)
        #expect(!task.isCompleted)
        #expect(area.recordedFocusSeconds == 0)
    }

    @Test func checkboxAndUnrequestedModelsStayUntouchedWhileMissingTargetsReset() throws {
        let context = ModelContext(container)
        let area = Area(name: "Requested", type: .neutral)
        let missingArea = Area(name: "Missing", type: .neutral)
        let untouchedArea = Area(name: "Untouched", type: .neutral)
        for value in [area, missingArea, untouchedArea] { context.insert(value) }
        let checkbox = Todo(title: "Checkbox", area: area, measurement: .checkbox,
                            plannedAmount: 1, actualProgress: 1, focusDurationSeconds: 42,
                            status: .completed, updatedAt: start)
        let missing = Todo(title: "Missing", area: missingArea, measurement: .minutes,
                           plannedAmount: 1, actualProgress: 10, focusDurationSeconds: 600,
                           status: .completed, updatedAt: start)
        let untouched = Todo(title: "Untouched", area: untouchedArea, measurement: .minutes,
                             actualProgress: 7, focusDurationSeconds: 420, updatedAt: start)
        for value in [checkbox, missing, untouched] { context.insert(value) }
        missingArea.recordedFocusSeconds = 600
        untouchedArea.recordedFocusSeconds = 420
        untouchedArea.updatedAt = start
        _ = insertSession(in: context, area: area, todo: checkbox, seconds: 600)
        _ = insertSession(in: context, area: untouchedArea, todo: untouched, seconds: 1_500)
        try context.save()
        let now = start.addingTimeInterval(5_000)

        try FlowProgressReconciler().reconcile(
            todos: [checkbox, missing], areas: [area, missingArea], modelContext: context, now: now
        )

        #expect(checkbox.recordedFocusSeconds == 42)
        #expect(checkbox.actualProgress == 1)
        #expect(checkbox.isCompleted)
        #expect(checkbox.updatedAt == start)
        #expect(area.recordedFocusSeconds == 600)
        #expect(missing.recordedFocusSeconds == 0)
        #expect(missing.actualProgress == 0)
        #expect(!missing.isCompleted)
        #expect(missingArea.recordedFocusSeconds == 0)
        #expect(untouched.recordedFocusSeconds == 420)
        #expect(untouched.actualProgress == 7)
        #expect(untouched.updatedAt == start)
        #expect(untouchedArea.recordedFocusSeconds == 420)
        #expect(untouchedArea.updatedAt == start)
    }

    @Test func repeatedReconcileAllPreservesRawNilTimestampsAndCleanContext() throws {
        let context = ModelContext(container)
        let emptyArea = Area(name: "Empty", type: .neutral, updatedAt: start)
        let countedArea = Area(name: "Counted", type: .neutral, updatedAt: start)
        context.insert(emptyArea)
        context.insert(countedArea)
        let emptyTask = Todo(title: "Empty", area: emptyArea, measurement: .minutes, updatedAt: start)
        let countedTask = Todo(title: "Counted", area: countedArea, measurement: .minutes,
                               plannedAmount: 10, actualProgress: 10, focusDurationSeconds: 600,
                               status: .completed, updatedAt: start)
        context.insert(emptyTask)
        context.insert(countedTask)
        countedArea.recordedFocusSeconds = 600
        _ = insertSession(in: context, area: countedArea, todo: countedTask, seconds: 600)
        try context.save()
        #expect(emptyArea.focusDurationSeconds == nil)
        #expect(emptyTask.focusDurationSeconds == nil)

        for offset in [6_000.0, 12_000.0] {
            try FlowProgressReconciler().reconcileAll(modelContext: context, now: start.addingTimeInterval(offset))
            #expect(!context.hasChanges)
            #expect(emptyArea.focusDurationSeconds == nil)
            #expect(emptyTask.focusDurationSeconds == nil)
            #expect(emptyArea.updatedAt == start)
            #expect(countedArea.updatedAt == start)
            #expect(emptyTask.updatedAt == start)
            #expect(countedTask.updatedAt == start)
            #expect(countedArea.recordedFocusSeconds == 600)
            #expect(countedTask.recordedFocusSeconds == 600)
        }
    }

    @discardableResult
    private func insertSession(
        in context: ModelContext, area: Area, todo: Todo?, seconds: Int,
        status: FlowSessionStatus = .completed
    ) -> FlowSession {
        let session = FlowSession(
            area: area, todo: todo, mode: .twentyFiveFive, status: status,
            startedAt: start, plannedEndAt: start.addingTimeInterval(1_500),
            endedAt: start.addingTimeInterval(Double(seconds)), plannedFocusDurationSeconds: 1_500,
            actualFocusDurationSeconds: seconds, plannedBreakDurationSeconds: 300,
            createdAt: start, updatedAt: start
        )
        context.insert(session)
        return session
    }

    private func insertSegment(
        in context: ModelContext, session: FlowSession, area: Area, todo: Todo?,
        from lower: Int, through upper: Int
    ) -> FlowSegment {
        let segment = FlowSegment(session: session, area: area, todo: todo,
                                  startedAt: start.addingTimeInterval(Double(lower)), startFocusSeconds: lower)
        segment.close(at: start.addingTimeInterval(Double(upper)), totalFocusSeconds: upper)
        context.insert(segment)
        return segment
    }
}

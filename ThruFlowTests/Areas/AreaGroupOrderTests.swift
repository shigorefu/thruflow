import Foundation
import Testing
@testable import ThruFlow

struct AreaGroupOrderTests {
#if THRUFLOW_LOCAL_BETA
    @Test func betaBoardFoldsOptionalIntoOrdinaryAndKeepsStoredOrder() {
        let visible = AreaGroupOrder.visibleOrder(from: "nice,habit,neutral")
        #expect(visible == [.habit, .neutral])
        #expect(AreaGroupOrder.group(for: .nice, in: visible) == .neutral)
        #expect(AreaGroupOrder.group(for: .habit, in: visible) == .habit)
        #expect(AreaGroupOrder.visibleOrder(from: AreaGroupOrder.encode(visible)) == visible)
    }
#endif

    @Test func defaultsToNormalHabitNice() {
        #expect(AreaGroupOrder.decode("") == [.neutral, .habit, .nice])
    }

    @Test func restoresValidUniqueValuesAndAppendsMissingTypes() {
        #expect(
            AreaGroupOrder.decode("nice,nice,habit,unknown") == [.nice, .habit, .neutral]
        )
    }

    @Test func movesAColumnForwardAndBackward() {
        let initial: [AreaType] = [.neutral, .habit, .nice]

        let movedForward = AreaGroupOrder.moving(.neutral, relativeTo: .nice, in: initial)
        #expect(movedForward == [.habit, .nice, .neutral])

        let movedBackward = AreaGroupOrder.moving(.neutral, relativeTo: .habit, in: movedForward)
        #expect(movedBackward == [.neutral, .habit, .nice])
    }

    @Test func encodingNormalizesIncompleteOrder() {
        #expect(AreaGroupOrder.encode([.nice]) == "nice,neutral,habit")
    }

#if os(macOS)
    @MainActor @Test func boardPreservesColumnOrderIncludingEmptyAndArchivedGroups() {
        let alpha = Area(name: "Alpha", type: .neutral, sortIndex: 1)
        let beta = Area(name: "Beta", type: .neutral, sortIndex: 1)
        let habit = Area(name: "Habit", type: .habit, sortIndex: 1)
        let archived = Area(name: "Archived", type: .nice, sortIndex: 0, archivedAt: .now)
        let order: [AreaType] = [.habit, .nice, .neutral]

        let data = MacAreaListData(
            areas: [beta, DefaultAreas.makeTaskInbox(), archived, habit, alpha], projects: [], order: order
        )
        #expect(data.activeBoard.groups.map(\.type) == order)
        #expect(data.activeBoard.groups.map { $0.areas.map(\.id) } == [[habit.id], [], [alpha.id, beta.id]])
        #expect(data.activeBoard.areas.map(\.id) == [habit.id, alpha.id, beta.id])
        #expect(data.archivedBoard.areas.map(\.id) == [archived.id])
    }
#endif
}

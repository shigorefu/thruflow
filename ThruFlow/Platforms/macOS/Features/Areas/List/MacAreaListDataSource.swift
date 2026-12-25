#if os(macOS)
import SwiftData
import SwiftUI

struct MacAreaListData {
    let areas: [Area]
    let projectsByArea: [UUID?: [Project]]
    let activeBoard: MacAreaBoardSnapshot
    let archivedBoard: MacAreaBoardSnapshot

    init(areas: [Area], projects: [Project], order: [AreaType]) {
        self.areas = areas
        projectsByArea = Dictionary(grouping: projects, by: { $0.area?.id })
        let visible = areas.filter { !DefaultAreas.isTaskInbox($0) }
        activeBoard = MacAreaBoardSnapshot(areas: visible.filter { !$0.isArchived }, order: order)
        archivedBoard = MacAreaBoardSnapshot(areas: visible.filter(\.isArchived), order: order)
    }
}

struct MacAreaBoardSnapshot {
    let areas: [Area]
    let groups: [AreaGroup]

    init(areas: [Area], order: [AreaType]) {
        func group(_ area: Area) -> AreaType { AreaGroupOrder.group(for: area.type, in: order) }
        self.areas = areas.sorted { lhs, rhs in
            if lhs.sortIndex != rhs.sortIndex { return lhs.sortIndex < rhs.sortIndex }
            if group(lhs) != group(rhs) {
                return (order.firstIndex(of: group(lhs)) ?? order.count)
                    < (order.firstIndex(of: group(rhs)) ?? order.count)
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        let byType = Dictionary(grouping: self.areas, by: group)
        groups = order.map { AreaGroup(type: $0, areas: byType[$0] ?? []) }
    }
}

struct MacAreaListDataSource: View {
    @Query(sort: \Area.sortIndex) private var areas: [Area]
    @Query(sort: \Project.createdAt) private var projects: [Project]

    let order: [AreaType]
    let onUpdate: (Result<MacAreaListData, Error>) -> Void

    var body: some View {
        let revision = Revision(
            order: order,
            areas: areas.map { RecordVersion(id: $0.id, updatedAt: $0.updatedAt) },
            projects: projects.map { RecordVersion(id: $0.id, updatedAt: $0.updatedAt) },
            failed: loadError != nil
        )
        Color.clear
            .onChange(of: revision, initial: true) { _, _ in
                if let loadError {
                    onUpdate(.failure(loadError))
                } else {
                    onUpdate(.success(MacAreaListData(
                        areas: areas,
                        projects: projects,
                        order: order
                    )))
                }
            }
    }

    private var loadError: Error? { _areas.fetchError ?? _projects.fetchError }

    private struct RecordVersion: Equatable {
        let id: UUID
        let updatedAt: Date
    }

    private struct Revision: Equatable {
        let order: [AreaType]
        let areas: [RecordVersion]
        let projects: [RecordVersion]
        let failed: Bool
    }
}
#endif

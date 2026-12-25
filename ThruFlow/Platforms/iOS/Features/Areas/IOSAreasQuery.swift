#if os(iOS)
import SwiftData
import SwiftUI

struct IOSAreaRecords {
    let revision: IOSAreasRevision
    let activeEditorAreas: [Area]
    let activeBoard: IOSAreaBoardSnapshot
    let archivedBoard: IOSAreaBoardSnapshot
    let projectsByArea: [UUID: [Project]]

    init(areas: [Area], projects: [Project], revision: IOSAreasRevision) {
        self.revision = revision
        activeEditorAreas = areas.filter { !$0.isArchived }
        let visible = areas.filter { !DefaultAreas.isTaskInbox($0) }
        activeBoard = IOSAreaBoardSnapshot(areas: visible.filter { !$0.isArchived }, order: revision.order)
        archivedBoard = IOSAreaBoardSnapshot(areas: visible.filter(\.isArchived), order: revision.order)
        let projectEntries = projects.compactMap { project in
            project.area.map { (areaID: $0.id, project: project) }
        }
        projectsByArea = Dictionary(grouping: projectEntries, by: \.areaID).mapValues { entries in
            let children = entries.map(\.project)
            return children.filter { !$0.isCompleted } + children.filter(\.isCompleted)
        }
    }
}

struct IOSAreaBoardSnapshot {
    struct Group: Identifiable {
        let type: AreaType
        let areas: [Area]

        var id: AreaType { type }
    }

    let groups: [Group]
    let areasByType: [AreaType: [Area]]

    init(areas: [Area], order: [AreaType]) {
        let typeIndexes = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, $0.offset) })
        func group(_ area: Area) -> AreaType { AreaGroupOrder.group(for: area.type, in: order) }
        let sorted = areas.sorted { lhs, rhs in
            if lhs.sortIndex != rhs.sortIndex { return lhs.sortIndex < rhs.sortIndex }
            if group(lhs) != group(rhs) {
                return (typeIndexes[group(lhs)] ?? order.count) < (typeIndexes[group(rhs)] ?? order.count)
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        let byType = Dictionary(grouping: sorted, by: group)
        areasByType = byType
        groups = order.map { Group(type: $0, areas: byType[$0] ?? []) }
    }
}

struct IOSAreasRevision: Equatable {
    struct RecordVersion: Equatable {
        let id: UUID
        let updatedAt: Date
    }

    let order: [AreaType]
    let areas: [RecordVersion]
    let projects: [RecordVersion]
}

struct IOSAreasQuery: View {
    @Query(sort: \Area.sortIndex) private var areas: [Area]
    @Query(sort: \Project.createdAt) private var projects: [Project]

    let order: [AreaType]
    let cachedRecords: IOSAreaRecords?
    let onUpdate: (Result<IOSAreaRecords, Error>) -> Void

    var body: some View {
        let revision = IOSAreasRevision(
            order: order,
            areas: areas.map { .init(id: $0.id, updatedAt: $0.updatedAt) },
            projects: projects.map { .init(id: $0.id, updatedAt: $0.updatedAt) }
        )
        let error = _areas.fetchError ?? _projects.fetchError
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: QueryRevision(records: revision, failed: error != nil), initial: true) { _, _ in
                if let error {
                    onUpdate(.failure(error))
                } else if let cachedRecords, cachedRecords.revision == revision {
                    onUpdate(.success(cachedRecords))
                } else {
                    onUpdate(.success(IOSAreaRecords(areas: areas, projects: projects, revision: revision)))
                }
            }
    }

    private struct QueryRevision: Equatable {
        let records: IOSAreasRevision
        let failed: Bool
    }
}
#endif

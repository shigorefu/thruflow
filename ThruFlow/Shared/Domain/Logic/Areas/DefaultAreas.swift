//
//  DefaultAreas.swift
//  ThruFlow
//
//

import Foundation
import SwiftData

nonisolated enum DefaultAreas {
    static let taskInboxName = String(localized: "その他")
    static let taskInboxSymbol = "📝"
    static let taskInboxColorHex = "#007AFF"

    /// Watch can start immediately when no usable Area exists. This is an
    /// existence check, never the general duplicate/history reconciliation.
    @discardableResult
    static func bootstrapIfNoActiveArea(modelContext: ModelContext, now: Date = .now) throws -> Area? {
        var descriptor = FetchDescriptor<Area>(predicate: #Predicate { $0.archivedAt == nil })
        descriptor.fetchLimit = 1
        guard try modelContext.fetch(descriptor).isEmpty else { return nil }
        let inbox = makeTaskInbox(now: now)
        modelContext.insert(inbox)
        try modelContext.save()
        return inbox
    }

    static func makeTaskInbox(now: Date = .now) -> Area {
        Area(
            name: taskInboxName,
            systemRole: .taskInbox,
            type: .neutral,
            symbolName: taskInboxSymbol,
            colorHex: taskInboxColorHex,
            createdAt: now,
            updatedAt: now
        )
    }

    static func existingTaskInbox(in areas: [Area]) -> Area? {
        areas
            .filter { isTaskInbox($0) }
            .min { canonicalOrder($0, $1) }
    }

    static func isTaskInbox(_ area: Area) -> Bool {
        !area.isArchived && isTaskInboxRecord(area)
    }

    static func isTaskInboxRecord(_ area: Area) -> Bool {
        if area.systemRole == .taskInbox {
            return true
        }

        return area.type == .neutral &&
            area.symbolName == taskInboxSymbol &&
            area.colorHex.caseInsensitiveCompare(taskInboxColorHex) == .orderedSame &&
            legacyTaskInboxNames.contains(area.name)
    }

    static func canonicalOrder(_ lhs: Area, _ rhs: Area) -> Bool {
        if lhs.createdAt != rhs.createdAt {
            return lhs.createdAt < rhs.createdAt
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static let legacyTaskInboxNames: Set<String> = [
        "その他", // localisation-audit: persisted-value
        "Other",
        "Другое",
    ]
}

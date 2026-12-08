//
//  AppDataResetActor.swift
//  ThruFlow
//

import Foundation
import SwiftData

@ModelActor
actor AppDataResetActor {
    func reset() async throws -> AppDataResetResult {
        let result = try AppDataResetService().reset(modelContext: modelContext)
#if os(iOS) || os(macOS)
        await DotsWidgetSnapshotCoordinator.shared.didReset(container: modelContainer)
#endif
        return result
    }
}

#if os(macOS) || os(iOS)
import SwiftUI

/// Presentation modes reuse one report projection on both native clients.
enum StatisticsQualityMode: String, CaseIterable, Identifiable {
    case flow, task, area, project

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .flow: String(localized: "集中")
        case .task: String(localized: "タスク")
        case .area: String(localized: "方向")
        case .project: String(localized: "プロジェクト")
        }
    }
}
#endif

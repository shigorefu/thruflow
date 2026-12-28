#if os(macOS)
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

extension AreaType {
    var macGroupTitle: String {
        switch self {
        case .neutral: String(localized: "タスク")
        case .habit: String(localized: "習慣一覧")
        case .nice: String(localized: "ナイス")
        }
    }
}

struct AreaGroup: Identifiable {
    let type: AreaType
    let areas: [Area]

    var id: String { type.rawValue }

    static func order(from rawValue: String) -> [AreaType] {
#if THRUFLOW_LOCAL_BETA
        // The Mac board keeps all Task subtypes together, regardless of the old column order.
        [.neutral]
#else
        AreaGroupOrder.visibleOrder(from: rawValue)
#endif
    }

    var title: String { type.macGroupTitle }

    var systemImage: String {
        switch type {
        case .neutral: "checklist"
        case .habit: "repeat"
        case .nice: "sparkles"
        }
    }
}

struct AreaSectionHeader: View {
    let group: AreaGroup
    let canReorder: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Image(systemName: group.systemImage)
                    .font(.headline)
                    .frame(width: 14)
                    .accessibilityHidden(true)

                Text(group.title)
                    .font(.headline)

                Text("\(group.areas.count)")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.12))
                    .clipShape(Capsule())

                Spacer(minLength: 0)

                if canReorder {
                    Image(systemName: "line.3.horizontal")
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(String(localized: "グループを並び替え"))
                }
            }

            if canReorder {
                Text(group.type.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
        .textCase(nil)
    }
}
#endif

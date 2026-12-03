#if os(macOS) || os(iOS)
import Combine
import SwiftUI

extension ConnectorProviderID {
    var connectorTitle: String {
        switch self {
        case .reminders: String(localized: "Appleリマインダー")
        case .todoist: "Todoist"
        }
    }

    var connectorAssetName: String {
        switch self {
        case .reminders: "ConnectorRemindersLogo"
        case .todoist: "ConnectorTodoistLogo"
        }
    }

    var connectorDescription: String {
        switch self {
        case .reminders:
            String(localized: "選んだリストの未完了リマインダーをタスクに取り込みます。")
        case .todoist:
            String(localized: "選んだプロジェクトの未完了タスクを取り込みます。")
        }
    }
}

/// Original vendor artwork; the adjacent provider name supplies its accessible label.
struct ConnectorProviderLogo: View {
    let provider: ConnectorProviderID
    var size: CGFloat = 28

    var body: some View {
        // Apple's bundled icon includes its standard transparent inset. Account for
        // that inset without cropping the artwork, so both visible marks align.
        let artworkSize = provider == .reminders ? size * 1.25 : size
        Image(decorative: provider.connectorAssetName)
            .renderingMode(.original)
            .resizable()
            .scaledToFit()
            .frame(width: artworkSize, height: artworkSize)
            // Todoist requires half the mark height as clear space on every side.
            .frame(width: size * 2, height: size * 2)
            .accessibilityHidden(true)
    }
}

struct ConnectorProviderRow: View {
    let provider: ConnectorProviderID
    let isConnected: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            ConnectorProviderLogo(provider: provider)
            VStack(alignment: .leading, spacing: 4) {
                Text(provider.connectorTitle)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                if isConnected {
                    Label(String(localized: "接続済み"), systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}

/// Each list row follows its provider. Busy work disables both switches because
/// authorization, disconnect and import share one serialized operation.
struct ConnectorProviderCard<Destination: View>: View {
    let provider: ConnectorProviderID
    let connectors: ConnectorStore
    private let destination: () -> Destination
    @State private var isEnabled: Bool?
    @State private var isBusy: Bool

    init(provider: ConnectorProviderID, connectors: ConnectorStore, @ViewBuilder destination: @escaping () -> Destination) {
        self.provider = provider
        self.connectors = connectors
        self.destination = destination
        _isEnabled = State(initialValue: connectors.connection(for: provider)?.isEnabled)
        _isBusy = State(initialValue: connectors.busyProvider != nil)
    }

    var body: some View {
        HStack(spacing: 12) {
            NavigationLink {
                destination()
            } label: {
                ConnectorProviderRow(provider: provider, isConnected: isEnabled != nil)
            }
            .accessibilityIdentifier("connectors.provider.\(provider.rawValue)")
            ConnectorActivationToggle(provider: provider, connectors: connectors, isEnabled: isEnabled, isBusy: isBusy)
                .labelsHidden()
        }
        .onReceive(connectors.$connections.map { connections in
            connections.first { $0.provider == provider }?.isEnabled
        }.removeDuplicates()) { isEnabled = $0 }
        .onReceive(connectors.$busyProvider.map { $0 != nil }.removeDuplicates()) { isBusy = $0 }
    }
}

#endif

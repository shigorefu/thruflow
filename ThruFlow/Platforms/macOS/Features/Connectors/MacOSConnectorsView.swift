#if os(macOS)
import Combine
import SwiftData
import SwiftUI

struct MacOSConnectorsView: View {
    @Environment(\.dismiss) private var dismiss
    let connectors: ConnectorStore

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(String(localized: "タスクを取り込むサービスを選べます。"))
                        .foregroundStyle(.secondary)
                }
                Section {
                    ForEach([ConnectorProviderID.reminders, .todoist], id: \.self) { provider in
                        MacConnectorProviderCard(provider: provider, connectors: connectors)
                    }
                } footer: {
                    Text(String(localized: "サービスごとに接続を設定できます。"))
                }
            }
            .formStyle(.grouped)
            .navigationTitle(String(localized: "コネクタ"))
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(String(localized: "完了")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("connectors.done")
            }
        }
        .frame(minWidth: 560, idealWidth: 620, minHeight: 480, idealHeight: 650)
    }
}

private struct MacConnectorProviderCard: View {
    let provider: ConnectorProviderID
    let connectors: ConnectorStore

    var body: some View {
        HStack(spacing: 12) {
            NavigationLink {
                MacOSConnectorDetailView(provider: provider)
            } label: {
                MacImportConnectorLabel(provider: provider, connectors: connectors)
            }
            .accessibilityIdentifier("connectors.provider.\(provider.rawValue)")

            ConnectorActivationToggle(provider: provider)
                .labelsHidden()
        }
    }
}

private struct MacImportConnectorLabel: View {
    let provider: ConnectorProviderID
    let connectors: ConnectorStore
    @State private var connection: ConnectorConnection?

    init(provider: ConnectorProviderID, connectors: ConnectorStore) {
        self.provider = provider
        self.connectors = connectors
        _connection = State(initialValue: connectors.connection(for: provider))
    }

    var body: some View {
        ConnectorProviderRow(provider: provider, connection: connection)
            .onReceive(connectors.$connections
                .map { $0.first { $0.provider == provider } }
                .removeDuplicates()
            ) { connection = $0 }
    }
}

private struct MacOSConnectorDetailView: View {
    let provider: ConnectorProviderID
    @Query(sort: \Area.sortIndex) private var areas: [Area]

    var body: some View {
        Form {
            ConnectorSetupSections(provider: provider, areas: areas)
        }
        .formStyle(.grouped)
        .navigationTitle(provider.connectorTitle)
    }
}
#endif

#if os(macOS)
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
                        ConnectorProviderCard(provider: provider, connectors: connectors) {
                            MacOSConnectorDetailView(provider: provider)
                        }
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

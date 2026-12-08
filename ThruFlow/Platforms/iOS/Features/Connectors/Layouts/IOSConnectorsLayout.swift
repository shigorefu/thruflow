#if os(iOS)
import SwiftUI

struct IOSConnectorsLayout<Detail: View>: View {
    let connectors: ConnectorStore
    let onDone: () -> Void
    @ViewBuilder let detail: (ConnectorProviderID) -> Detail

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(String(localized: "タスクを取り込むサービスを選べます。"))
                        .foregroundStyle(.secondary)
                }
                Section {
                    ForEach([ConnectorProviderID.reminders, .todoist], id: \.self) { provider in
                        ConnectorProviderCard(provider: provider, connectors: connectors) {
                            detail(provider)
                        }
                    }
                } footer: {
                    Text(String(localized: "サービスごとに接続を設定できます。"))
                }
            }
            .listStyle(.insetGrouped)
            .iosCenteredNavigationTitle(String(localized: "コネクタ"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完了"), action: onDone)
                        .accessibilityIdentifier("connectors.done")
                }
            }
        }
    }
}

struct IOSConnectorDetailLayout: View {
    let provider: ConnectorProviderID
    let areas: [Area]
    let onDone: () -> Void

    var body: some View {
        Form {
            ConnectorSetupSections(provider: provider, areas: areas)
        }
        .iosCenteredNavigationTitle(provider.connectorTitle)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(String(localized: "完了"), action: onDone)
                    .accessibilityIdentifier("connectors.done")
            }
        }
    }
}
#endif

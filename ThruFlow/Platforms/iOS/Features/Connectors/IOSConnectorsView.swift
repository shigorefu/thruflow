#if os(iOS)
import SwiftData
import SwiftUI

struct IOSConnectorsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var connectors: ConnectorStore

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(String(localized: "タスクを取り込むサービスを選べます。"))
                        .foregroundStyle(.secondary)
                }
                Section {
                    ForEach([ConnectorProviderID.reminders, .todoist], id: \.self) { provider in
                        HStack(spacing: 12) {
                            NavigationLink {
                                IOSConnectorDetailView(provider: provider, onDone: { dismiss() })
                            } label: {
                                ConnectorProviderRow(
                                    provider: provider,
                                    connection: connectors.connection(for: provider)
                                )
                            }
                            .accessibilityIdentifier("connectors.provider.\(provider.rawValue)")
                            ConnectorActivationToggle(provider: provider)
                                .labelsHidden()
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
                    Button(String(localized: "完了")) { dismiss() }
                        .accessibilityIdentifier("connectors.done")
                }
            }
        }
    }
}

private struct IOSConnectorDetailView: View {
    let provider: ConnectorProviderID
    let onDone: () -> Void
    @Query(sort: \Area.sortIndex) private var areas: [Area]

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

#if os(macOS) || os(iOS)
import SwiftData
import SwiftUI

struct ConnectorActivationToggle: View {
    @Environment(\.modelContext) private var modelContext
    let provider: ConnectorProviderID
    let connectors: ConnectorStore
    let isEnabled: Bool?
    let isBusy: Bool

    var body: some View {
        Toggle(isOn: Binding(
            get: { isEnabled == true },
            set: { enabled in
                do {
                    try connectors.setEnabled(enabled, for: provider)
                    if enabled { connectors.requestConfiguredSync(modelContext: modelContext) }
                }
                catch { connectors.errorMessage = error.localizedDescription }
            }
        )) {
            Text(provider.connectorTitle)
        }
        .toggleStyle(.switch)
        .disabled(isEnabled == nil || isBusy)
        .accessibilityIdentifier("connectors.enabled.\(provider.rawValue)")
    }
}

#endif

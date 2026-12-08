#if os(iOS)
import SwiftData
import SwiftUI

struct IOSConnectorsView: View {
    @Environment(\.dismiss) private var dismiss
    let connectors: ConnectorStore

    var body: some View {
        IOSConnectorsLayout(connectors: connectors, onDone: { dismiss() }) { provider in
            IOSConnectorDetailView(provider: provider, onDone: { dismiss() })
        }
    }
}

private struct IOSConnectorDetailView: View {
    let provider: ConnectorProviderID
    let onDone: () -> Void
    @Query(sort: \Area.sortIndex) private var areas: [Area]

    var body: some View {
        IOSConnectorDetailLayout(provider: provider, areas: areas, onDone: onDone)
    }
}
#endif

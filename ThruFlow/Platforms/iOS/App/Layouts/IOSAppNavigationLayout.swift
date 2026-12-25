#if os(iOS)
import SwiftUI

/// Selects the native OS navigation container, without branching on device or width.
/// The root owns route and feature state; each container retains its tab stacks
/// when the system switches between compact and expanded presentation.
struct IOSAppNavigationLayout<Destination: View>: View {
    @Binding var selection: IOSAppRoute
    let openConnectors: () -> Void
    let openSettings: () -> Void
    @ViewBuilder let destination: (IOSAppRoute) -> Destination

    var body: some View {
        IOSAppAdaptiveTabsLayout(selection: $selection, destination: destination) {
            sidebarActions(minimumHeight: 44)
        }
    }

    @ViewBuilder
    private func sidebarActions(minimumHeight: CGFloat? = nil) -> some View {
        Button(action: openConnectors) {
            ConnectorNavigationLabel()
                .frame(maxWidth: .infinity, minHeight: minimumHeight, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("connectors.open")

        Button(action: openSettings) {
            IOSAppRouteLabel(route: .settings)
                .frame(maxWidth: .infinity, minHeight: minimumHeight, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(IOSAppRoute.settings.title)
        .accessibilityIdentifier("settings.open")
    }
}

struct IOSAppRouteLabel: View {
    let route: IOSAppRoute

    var body: some View {
        if route == .flow {
            Label {
                Text(route.title)
            } icon: {
                FlowMenuIcon(width: 22)
            }
        } else {
            Label(route.title, systemImage: route.systemImage)
        }
    }
}

struct IOSAppTabContentLayout<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
    }
}
#endif

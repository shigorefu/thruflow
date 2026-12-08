#if os(iOS)
import SwiftUI

/// Selects the native OS navigation container, without branching on device or width.
/// The root owns route and feature state; each container retains its tab stacks
/// when the system switches between compact and expanded presentation.
struct IOSAppNavigationLayout<Destination: View>: View {
    @Binding var selection: IOSAppRoute
    @Binding var compactColumn: NavigationSplitViewColumn
    let openConnectors: () -> Void
    let openSettings: () -> Void
    @ViewBuilder let destination: (IOSAppRoute) -> Destination

    var body: some View {
        if #available(iOS 18.0, *) {
            IOSAppAdaptiveTabsLayout(selection: $selection, destination: destination) {
                sidebarActions(minimumHeight: 44)
            }
        } else {
            IOSAppLegacyNavigationLayout(
                selection: $selection,
                compactColumn: $compactColumn,
                destination: destination
            ) {
                sidebarActions()
            }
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
        if #available(iOS 26.0, *) {
            content()
                .toolbarBackgroundVisibility(.hidden, for: .tabBar)
                .scrollEdgeEffectHidden(true, for: .bottom)
        } else if #available(iOS 18.0, *) {
            content().toolbarBackgroundVisibility(.hidden, for: .tabBar)
        } else {
            content().toolbarBackground(.hidden, for: .tabBar)
        }
    }
}
#endif

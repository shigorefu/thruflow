#if os(iOS)
import SwiftUI

/// iOS 17 keeps a single tab hierarchy inside the split view's detail. Width
/// changes only update navigation visibility, preserving destinations and drafts.
struct IOSAppLegacyNavigationLayout<Destination: View, SidebarActions: View>: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Binding var selection: IOSAppRoute
    @Binding var compactColumn: NavigationSplitViewColumn
    @ViewBuilder let destination: (IOSAppRoute) -> Destination
    @ViewBuilder let sidebarActions: () -> SidebarActions

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $compactColumn) {
            List(selection: sidebarSelection) {
                ForEach(IOSAppRoute.tabs) { route in
                    IOSAppRouteLabel(route: route)
                        .tag(route)
                }
                sidebarActions()
                    .selectionDisabled()
            }
            .navigationTitle(String(localized: "スルフロ"))
            .navigationSplitViewColumnWidth(min: 220, ideal: 250)
        } detail: {
            tabs
        }
        .navigationSplitViewStyle(.balanced)
        .onChange(of: horizontalSizeClass) { _, sizeClass in
            if sizeClass == .compact { compactColumn = .detail }
        }
    }

    private var sidebarSelection: Binding<IOSAppRoute?> {
        Binding(
            get: { selection },
            set: { route in
                guard let route else { return }
                selection = route
                compactColumn = .detail
            }
        )
    }

    private var tabs: some View {
        TabView(selection: $selection) {
            ForEach(IOSAppRoute.tabs) { route in
                NavigationStack {
                    IOSAppTabContentLayout {
                        destination(route)
                    }
                    .toolbar(horizontalSizeClass == .regular ? .hidden : .visible, for: .tabBar)
                }
                .tabItem {
                    IOSAppRouteLabel(route: route)
                }
                .tag(route)
                .accessibilityLabel(route.title)
            }
        }
        .tint(.accentColor)
    }
}
#endif

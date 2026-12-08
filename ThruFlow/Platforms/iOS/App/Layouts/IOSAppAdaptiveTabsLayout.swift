#if os(iOS)
import SwiftUI

@available(iOS 18.0, *)
struct IOSAppAdaptiveTabsLayout<Destination: View, SidebarActions: View>: View {
    @Binding var selection: IOSAppRoute
    @ViewBuilder let destination: (IOSAppRoute) -> Destination
    @ViewBuilder let sidebarActions: () -> SidebarActions

    var body: some View {
        adaptiveTabContent
            .tabViewStyle(.sidebarAdaptable)
            .defaultAdaptableTabBarPlacement(ScreenshotMode.isEnabled() ? .tabBar : .sidebar)
            .tabViewSidebarFooter {
                VStack(spacing: 0) {
                    sidebarActions()
                }
                // The system already insets the sidebar footer.
                .padding(.horizontal, 2)
            }
            .tint(.accentColor)
    }

    @ViewBuilder
    private var adaptiveTabContent: some View {
        if #available(iOS 26.0, *) {
            tabs.tabBarMinimizeBehavior(.onScrollDown)
        } else {
            tabs
        }
    }

    private var tabs: some View {
        TabView(selection: $selection) {
            ForEach(IOSAppRoute.tabs) { route in
                Tab(value: route) {
                    NavigationStack {
                        IOSAppTabContentLayout {
                            destination(route)
                        }
                    }
                } label: {
                    IOSAppRouteLabel(route: route)
                }
            }
        }
    }
}
#endif

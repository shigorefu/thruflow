import Combine
import CoreData
import SwiftData
import SwiftUI

struct IOSRootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @EnvironmentObject private var onboarding: OnboardingStore

    @State private var selection = IOSAppRoute.flow
    @State private var showsSettings = false
    @State private var showsConnectors = false
    @State private var selectedHistoryDate = Date.now
    @State private var flowCards = IOSFlowDashboardCards()
    @State private var statisticsCache = StatisticsPresentationCache()
    @State private var statisticsSelection = StatisticsPeriodFilter()
    @State private var tasksPresentation = IOSTasksPresentationState()
    @State private var compactColumn = NavigationSplitViewColumn.detail
    let connectors: ConnectorStore

    init(connectors: ConnectorStore) {
        self.connectors = connectors
        let initialRoute: IOSAppRoute = switch ScreenshotMode.initialScreen() {
        case .flow: .flow
        case .tasks: .tasks
        case .history: .history
        case .directions: .areas
        case .statistics, .statisticsTrend, .statisticsBreakdown, .statisticsDots: .statistics
        }
        _selection = State(initialValue: initialRoute)
        if ScreenshotMode.isEnabled() {
            _selectedHistoryDate = State(initialValue: ScreenshotMode.referenceDate)
            _statisticsSelection = State(initialValue: StatisticsPeriodFilter(
                period: .month,
                anchorDate: ScreenshotMode.referenceDate
            ))
        }
    }

    private var selectionBinding: Binding<IOSAppRoute> {
        Binding(
            get: { selection },
            set: { selection = $0 }
        )
    }

    var body: some View {
        Group {
            if #available(iOS 18.0, *) {
                adaptiveTabs
            } else {
                legacyNavigation
            }
        }
        .sheet(isPresented: $showsSettings) {
            NavigationStack {
                IOSSettingsView()
            }
        }
        .sheet(isPresented: $showsConnectors) {
            IOSConnectorsView(connectors: connectors)
        }
        .background {
            if onboarding.isPresented {
                IOSOnboardingWorkspace(onboarding: onboarding)
            }
        }
        .onOpenURL { url in
            guard url.scheme == "thruflow" else { return }
            switch url.host {
            case "flow":
                selectionBinding.wrappedValue = .flow
            case "tasks":
                selectionBinding.wrappedValue = .tasks
            case "statistics":
                selectionBinding.wrappedValue = .statistics
            default:
                break
            }
        }
        .onAppear {
            showOnboardingScreenIfNeeded()
        }
        .trackStatisticsChanges(in: statisticsCache)
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)
            .merge(with: NotificationCenter.default.publisher(for: .NSPersistentStoreRemoteChange))
            .receive(on: RunLoop.main)) { notification in
                guard PersistenceChangeScope.affects(notification, entities: ["Todo", "Direction", "Project"]) else { return }
                tasksPresentation.persistenceRevision &+= 1
        }
        .onChange(of: onboarding.step) { _, _ in
            showOnboardingScreenIfNeeded()
        }
        .onChange(of: onboarding.isPresented) { _, isPresented in
            if isPresented {
                showOnboardingScreenIfNeeded()
            } else {
                selectionBinding.wrappedValue = .flow
            }
        }
    }

    @available(iOS 18.0, *)
    private var adaptiveTabs: some View {
        // Keep the same destination hierarchy when the system changes between
        // tabs and sidebar, so feature drafts and presented editors survive.
        adaptiveTabContent
            .tabViewStyle(.sidebarAdaptable)
            .defaultAdaptableTabBarPlacement(ScreenshotMode.isEnabled() ? .tabBar : .sidebar)
            .tabViewSidebarFooter {
                VStack(spacing: 0) {
                    sidebarActions(minimumHeight: 44)
                }
                // The system already insets the sidebar footer.
                .padding(.horizontal, 2)
            }
            .tint(.accentColor)
    }

    @available(iOS 18.0, *)
    @ViewBuilder
    private var adaptiveTabContent: some View {
        if #available(iOS 26.0, *) {
            modernTabs.tabBarMinimizeBehavior(.onScrollDown)
        } else {
            modernTabs
        }
    }

    @available(iOS 18.0, *)
    private var modernTabs: some View {
        TabView(selection: selectionBinding) {
            ForEach(IOSAppRoute.tabs) { route in
                Tab(value: route) {
                    NavigationStack {
                        tabContent(for: route)
                    }
                } label: {
                    routeLabel(for: route)
                }
            }
        }
    }

    @ViewBuilder
    private func sidebarActions(minimumHeight: CGFloat? = nil) -> some View {
        Button { showsConnectors = true } label: {
            ConnectorNavigationLabel()
                .frame(maxWidth: .infinity, minHeight: minimumHeight, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("connectors.open")

        Button { showsSettings = true } label: {
            routeLabel(for: .settings)
                .frame(maxWidth: .infinity, minHeight: minimumHeight, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(IOSAppRoute.settings.title)
        .accessibilityIdentifier("settings.open")
    }

    /// The same tab stacks survive width changes on iOS 17. Only the visible
    /// navigation control switches between the sidebar and the bottom bar.
    private var legacyNavigation: some View {
        NavigationSplitView(preferredCompactColumn: $compactColumn) {
            List(selection: sidebarSelectionBinding) {
                ForEach(IOSAppRoute.tabs) { route in
                    routeLabel(for: route)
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

    private var sidebarSelectionBinding: Binding<IOSAppRoute?> {
        Binding(
            get: { selection },
            set: { route in
                guard let route else { return }
                selectionBinding.wrappedValue = route
                compactColumn = .detail
            }
        )
    }

    private var tabs: some View {
        TabView(selection: selectionBinding) {
            ForEach(IOSAppRoute.tabs) { route in
                NavigationStack {
                    tabContent(for: route)
                        .toolbar(horizontalSizeClass == .regular ? .hidden : .visible, for: .tabBar)
                }
                .tabItem {
                    routeLabel(for: route)
                }
                .tag(route)
                .accessibilityLabel(route.title)
            }
        }
        .tint(.accentColor)
    }

    @ViewBuilder
    private func tabContent(for route: IOSAppRoute) -> some View {
        let content = destination(for: route)
        if #available(iOS 26.0, *) {
            content
                .toolbarBackgroundVisibility(.hidden, for: .tabBar)
                .scrollEdgeEffectHidden(true, for: .bottom)
        } else if #available(iOS 18.0, *) {
            content.toolbarBackgroundVisibility(.hidden, for: .tabBar)
        } else {
            content.toolbarBackground(.hidden, for: .tabBar)
        }
    }

    @ViewBuilder
    private func routeLabel(for route: IOSAppRoute) -> some View {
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

    private func isPresented(_ route: IOSAppRoute) -> Bool {
        scenePhase == .active && selection == route && !showsSettings && !showsConnectors
            && onboarding.presentation == nil
    }

    @ViewBuilder
    private func destination(for route: IOSAppRoute) -> some View {
        switch route {
        case .flow:
            IOSFlowView(
                isVisible: isPresented(.flow) && !onboarding.isPresented,
                cards: flowCards,
                open: open
            )
        case .tasks:
            IOSTasksView(isVisible: isPresented(.tasks),
                         presentation: tasksPresentation)
        case .history:
            IOSHistoryView(isVisible: isPresented(.history), selectedDate: $selectedHistoryDate)
        case .areas:
            IOSAreasView(isVisible: isPresented(.areas))
        case .statistics:
            IOSStatisticsView(
                isVisible: isPresented(.statistics),
                cache: statisticsCache,
                selection: $statisticsSelection
            ) { date in
                selectedHistoryDate = date
                selectionBinding.wrappedValue = .history
            }
        case .connectors:
            IOSConnectorsView(connectors: connectors)
        case .settings:
            IOSSettingsView()
        }
    }

    private func open(_ route: IOSAppRoute) {
        if route == .settings {
            showsSettings = true
        } else if route == .connectors {
            showsConnectors = true
        } else {
            selectionBinding.wrappedValue = route
        }
    }

    private func showOnboardingScreenIfNeeded() {
        guard onboarding.isPresented else { return }
        let route: IOSAppRoute = switch onboarding.step.screen {
        case .flow: .flow
        case .areas: .areas
        case .tasks: .tasks
        case .history: .history
        case .statistics: .statistics
        }

        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            selection = route
        }
    }
}

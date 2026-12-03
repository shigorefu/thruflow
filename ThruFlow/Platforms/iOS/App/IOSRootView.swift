import Combine
import CoreData
import SwiftData
import SwiftUI

struct IOSRootView: View {
    @Environment(\.scenePhase) private var scenePhase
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
        IOSAppNavigationLayout(
            selection: selectionBinding,
            compactColumn: $compactColumn,
            openConnectors: { showsConnectors = true },
            openSettings: { showsSettings = true },
            destination: { destination(for: $0) }
        )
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

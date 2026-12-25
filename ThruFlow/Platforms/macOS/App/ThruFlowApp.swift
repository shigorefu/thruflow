//
//  ThruFlowApp.swift
//  ThruFlow
//
//  Created by エドワード on 2026/07/08.
//

import AppKit
import SwiftData
import SwiftUI

enum MacOSWindowID {
    static let main = "main"
}

@main
struct ThruFlowApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var activeFlowStore: ActiveFlowStore
    @StateObject private var settings: AppSettings
    @StateObject private var onboarding: OnboardingStore
    @StateObject private var connectors: ConnectorStore
    @StateObject private var editorWindows = MacEditorWindows()
    @StateObject private var taskReminders = TaskReminderScheduler()
    @NSApplicationDelegateAdaptor(MacOSAppDelegate.self) private var appDelegate

    private let sharedModelContainer: ModelContainer
    private let appDefaults: UserDefaults
    private let usesLiveServices: Bool

    init() {
        let arguments = ProcessInfo.processInfo.arguments
        let isScreenshotMode = ScreenshotMode.isEnabled(arguments: arguments)
        let isDemo = AppModelContainerFactory.usesDemoData
        let usesLiveServices = !isDemo && !isScreenshotMode
        self.usesLiveServices = usesLiveServices
        let defaults: UserDefaults
        if isDemo {
            let domain = "com.shigorefu.thruflow.demo.preferences"
            guard let demoDefaults = UserDefaults(suiteName: domain) else {
                preconditionFailure("Unable to open demo preferences")
            }
            demoDefaults.removePersistentDomain(forName: domain)
            demoDefaults.set(true, forKey: "onboarding.didComplete.v1")
            defaults = demoDefaults
        } else {
            defaults = ScreenshotMode.configuredDefaults(arguments: arguments)
        }
        let liveActivities: any LiveActivityService = !usesLiveServices
            ? NoopLiveActivityService()
            : MacOSFlowWidgetService()

        appDefaults = defaults
        sharedModelContainer = AppModelContainerFactory.make()
        _activeFlowStore = StateObject(wrappedValue: ActiveFlowStore(
            defaults: defaults,
            notifications: usesLiveServices ? nil : ScreenshotFlowNotificationService(),
            liveActivities: liveActivities
        ))
        let settings = AppSettings(defaults: defaults)
        _settings = StateObject(wrappedValue: settings)
        if !ScreenshotMode.isEnabled(), !AppModelContainerFactory.usesDemoData,
           ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
           !ProcessInfo.processInfo.arguments.contains("--uitesting") {
            DotsWidgetSnapshotCoordinator.shared.start(container: sharedModelContainer,
                calendar: settings.effectiveCalendar, dayBoundary: settings.dayBoundary)
        }
        _onboarding = StateObject(wrappedValue: OnboardingStore(defaults: defaults, arguments: arguments))
        _connectors = StateObject(wrappedValue: ConnectorStore(
            defaults: defaults, credentials: isDemo ? InMemoryConnectorCredentials() : nil
        ))
    }

    var body: some Scene {
        WindowGroup("ThruFlow", id: MacOSWindowID.main) {
            MacOSRootView(connectors: connectors)
                .id(onboarding.applicationDataResetRevision)
                .onboardingJourney(store: onboarding)
                .persistenceIssuePresenter()
                .environmentObject(activeFlowStore)
                .environmentObject(onboarding)
                .environmentObject(connectors)
                .environmentObject(editorWindows)
                .appSettingsEnvironment(settings)
                .defaultAppStorage(appDefaults)
                .onAppear {
                    guard !ScreenshotMode.isEnabled() else { return }
                    if usesLiveServices {
                        connectors.observeUserActions(modelContainer: sharedModelContainer)
                    }
                    taskReminders.start(
                        modelContext: sharedModelContainer.mainContext,
                        calendar: settings.effectiveCalendar
                    )
                    activeFlowStore.clearNotificationBadge()
                    activeFlowStore.beginSynchronization(
                        modelContext: sharedModelContainer.mainContext
                    )
                }
                .task {
                    await PersistenceIssueCenter.shared.beginCloudKitMonitoring(
                        isEnabled: AppModelContainerFactory.usesCloudKitForCurrentProcess,
                        containerIdentifier: AppModelContainerFactory.cloudKitContainerIdentifier
                    )
                }
                .task(id: scenePhase) {
                    guard scenePhase == .active, !ScreenshotMode.isEnabled() else { return }
                    taskReminders.start(
                        modelContext: sharedModelContainer.mainContext,
                        calendar: settings.effectiveCalendar
                    )
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    activeFlowStore.flushPendingModeChange()
                }
                .onChange(of: scenePhase) { _, phase in
                    guard !ScreenshotMode.isEnabled() else { return }
                    if phase == .active {
                        activeFlowStore.clearNotificationBadge()
                        activeFlowStore.beginSynchronization(
                            modelContext: sharedModelContainer.mainContext
                        )
                    } else {
                        activeFlowStore.endSynchronization()
                    }
                }
                .background {
                    if ScreenshotMode.isEnabled() {
                        ScreenshotWindowActivationAnchor()
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    if !onboarding.isPresented, usesLiveServices {
                        ProductWidgetSnapshotSyncView()
                            .environment(\.calendar, settings.effectiveCalendar)
                            .environment(\.appDayBoundary, settings.dayBoundary)
                        ReviewRequestGate()
                    }
                }
#if THRUFLOW_LOCAL_BETA
                .betaWorkspace(sharedModelContainer)
#endif
        }
        .modelContainer(sharedModelContainer)
        .defaultSize(width: 1_280, height: 800)

        WindowGroup("ThruFlow", id: MacEditorWindows.sceneID, for: UUID.self) { $requestID in
            MacEditorWindow(id: requestID)
                .environmentObject(editorWindows)
                .environmentObject(activeFlowStore)
                .environmentObject(onboarding)
                .environmentObject(connectors)
                .appSettingsEnvironment(settings)
                .defaultAppStorage(appDefaults)
                .persistenceIssuePresenter()
#if THRUFLOW_LOCAL_BETA
                .betaWorkspace(sharedModelContainer)
#endif
        }
        .modelContainer(sharedModelContainer)
        .defaultSize(width: 620, height: 700)
        .windowResizability(.contentMinSize)
        .commandsRemoved()

        MenuBarExtra {
            FlowMiniPlayerView(style: .dashboard, taskSuggestionsBelow: true)
                .environmentObject(activeFlowStore)
                .appSettingsEnvironment(settings)
                .defaultAppStorage(appDefaults)
                .frame(width: 310, height: 410)
                .padding(16)
                .onAppear {
                    guard !ScreenshotMode.isEnabled() else { return }
                    taskReminders.start(
                        modelContext: sharedModelContainer.mainContext,
                        calendar: settings.effectiveCalendar
                    )
                }
#if THRUFLOW_LOCAL_BETA
                .betaWorkspace(sharedModelContainer)
#endif
        } label: {
            MacOSFlowMenuBarLabel()
                .environmentObject(activeFlowStore)
        }
        .menuBarExtraStyle(.window)
        .modelContainer(sharedModelContainer)

        Settings {
            MacOSSettingsView()
                .environmentObject(activeFlowStore)
                .environmentObject(onboarding)
                .appSettingsEnvironment(settings)
                .defaultAppStorage(appDefaults)
#if THRUFLOW_LOCAL_BETA
                .betaWorkspace(sharedModelContainer)
#endif
        }
        .modelContainer(sharedModelContainer)
    }
}

/// Activate only the screenshot window after AppKit attaches its native host.
private struct ScreenshotWindowActivationAnchor: NSViewRepresentable {
    func makeNSView(context: Context) -> ScreenshotWindowActivationView {
        ScreenshotWindowActivationView()
    }

    func updateNSView(_ nsView: ScreenshotWindowActivationView, context: Context) {}
}

private final class ScreenshotWindowActivationView: NSView {
    private weak var activatedWindow: NSWindow?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard ScreenshotMode.isEnabled(), let window, activatedWindow !== window else { return }
        activatedWindow = window
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window, self.window === window, ScreenshotMode.isEnabled() else { return }
            NSApplication.shared.activate()
            window.makeKeyAndOrderFront(nil)
        }
    }
}

private extension View {
    func appSettingsEnvironment(_ settings: AppSettings) -> some View {
        environmentObject(settings)
            .environment(\.calendar, settings.effectiveCalendar)
            .environment(\.appDayBoundary, settings.dayBoundary)
            .environment(\.locale, settings.effectiveLocale)
            .preferredColorScheme(settings.colorScheme)
    }
}

private extension AppSettings {
    var colorScheme: ColorScheme? {
        switch appearance {
        case .system:
            nil
        case .light:
            .light
        case .dark:
            .dark
        }
    }
}

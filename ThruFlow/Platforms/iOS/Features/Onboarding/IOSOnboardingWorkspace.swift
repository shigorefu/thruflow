#if os(iOS)
import SwiftData
import SwiftUI

/// Keep an open editor and its draft alive when the scene moves to the background.
struct IOSOnboardingWorkspace: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appDayBoundary) private var dayBoundary
    @Environment(\.calendar) private var calendar
    @ObservedObject var onboarding: OnboardingStore
    @State private var records = OnboardingRecords()

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .background {
                if scenePhase == .active {
                    IOSOnboardingQueries(onboarding: onboarding) { records = $0 }
                }
            }
            .sheet(item: Binding(
                get: { onboarding.presentation },
                set: { if $0 == nil { onboarding.dismissPresentation() } }
            )) { presentation in
                IOSOnboardingSheet(
                    onboarding: onboarding,
                    presentation: presentation,
                    areas: records.areas,
                    calendar: calendar,
                    dayBoundary: dayBoundary,
                    hasExternalWorkspaceContent: { areaID, taskID in
                        records.hasUserContent(onboarding, excludingAreaID: areaID, excludingTaskID: taskID)
                    }
                )
            }
    }
}

private struct OnboardingRecords: Equatable {
    var areas: [Area] = []
    var todos: [Todo] = []
    var sessions: [FlowSession] = []
    var breaks: [FlowBreak] = []

    @MainActor
    func hasUserContent(
        _ onboarding: OnboardingStore,
        excludingAreaID: UUID? = nil,
        excludingTaskID: UUID? = nil
    ) -> Bool {
        OnboardingWorkspaceInspector.inspect(
            areas: areas.filter { $0.id != onboarding.createdAreaID && $0.id != excludingAreaID },
            todos: todos.filter { $0.id != onboarding.createdTaskID && $0.id != excludingTaskID },
            flowSessions: sessions,
            flowBreaks: breaks
        ).hasUserContent
    }
}

private struct IOSOnboardingQueries: View {
    @ObservedObject var onboarding: OnboardingStore
    @Query(sort: \Area.sortIndex) private var areas: [Area]
    @Query private var todos: [Todo]
    @Query private var sessions: [FlowSession]
    @Query private var breaks: [FlowBreak]
    let onUpdate: (OnboardingRecords) -> Void

    init(onboarding: OnboardingStore, onUpdate: @escaping (OnboardingRecords) -> Void) {
        self.onboarding = onboarding
        self.onUpdate = onUpdate
        var todoDescriptor = FetchDescriptor<Todo>(
            predicate: #Predicate { $0.deletedAt == nil },
            sortBy: [SortDescriptor(\Todo.createdAt)]
        )
        // The saved guide Task and a Task being confirmed may both be excluded.
        todoDescriptor.fetchLimit = 3
        _todos = Query(todoDescriptor)

        var sessionDescriptor = FetchDescriptor<FlowSession>(
            sortBy: [SortDescriptor(\FlowSession.startedAt)]
        )
        sessionDescriptor.fetchLimit = 1
        _sessions = Query(sessionDescriptor)

        var breakDescriptor = FetchDescriptor<FlowBreak>(
            predicate: #Predicate { $0.deletedAt == nil },
            sortBy: [SortDescriptor(\FlowBreak.startedAt)]
        )
        breakDescriptor.fetchLimit = 1
        _breaks = Query(breakDescriptor)
    }

    var body: some View {
        let records = OnboardingRecords(areas: areas, todos: todos, sessions: sessions, breaks: breaks)
        let hasUserContent = records.hasUserContent(onboarding)
        Color.clear
            .onChange(of: records, initial: true) { _, records in onUpdate(records) }
            .task(id: hasUserContent) {
                if !hasUserContent, onboarding.launchKind == .firstRun,
                   onboarding.experience == .undecided, AppModelContainerFactory.usesCloudKitForCurrentProcess {
                    await OnboardingWorkspaceSettler.waitForInitialImportOrTimeout()
                }
                guard !Task.isCancelled, onboarding.isPresented else { return }
                onboarding.resolveWorkspace(hasUserContent: hasUserContent)
            }
    }
}
#endif

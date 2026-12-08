import SwiftData
import SwiftUI

struct FlowDashboardView: View {
    @Environment(\.scenePhase) private var scenePhase
    let isVisible: Bool
    let isWindowVisible: Bool
    let areas: [Area]
    let cards: MacFlowDashboardCards
    let onOpenTasks: (TaskCalendarFilter) -> Void
    @State private var preparesDashboard = false

    private var isExposed: Bool { isVisible && isWindowVisible }
    private var presentationActive: Bool { isExposed && scenePhase == .active }

    var body: some View {
        GeometryReader { viewport in
            let width = min(max(0, viewport.size.width - 40), 1320)
            let layout = FlowDashboardLayout(width: width, height: max(0, viewport.size.height - 40))
            ScrollView {
                layout {
                    FlowDashboardStage(cards: cards, isVisible: isExposed,
                                       isActive: presentationActive, isSelected: isVisible)
                    FlowDashboardPlayer(isActive: presentationActive)
                    FlowDashboardTaskColumns(cards: cards, areas: areas, scrollsRows: layout.isWide,
                                             isVisible: isVisible, onOpenTasks: onOpenTasks)
                    FlowDashboardStatisticsPanel(cards: cards)
                }
                .frame(width: width)
                .padding(20)
                .frame(maxWidth: .infinity)
            }
        }
        .background { FlowDashboardBackdrop().ignoresSafeArea() }
        .background {
            if isExposed && preparesDashboard {
                FlowDashboardData(areas: areas, cards: cards)
            }
        }
        .navigationTitle(isVisible ? String(localized: "Flow") : "")
        .task(id: isExposed) {
            preparesDashboard = false
            guard isExposed else { return }
            await Task.yield()
            if !Task.isCancelled { preparesDashboard = true }
        }
    }
}

private struct FlowDashboardPlayer: View {
    let isActive: Bool
    @State private var isInViewport = true

    var body: some View {
        FlowMiniPlayerView(style: .dashboard, isVisible: isActive && isInViewport)
            .onFlowCardVisibilityChange { isInViewport = $0 }
    }
}

private struct FlowDashboardBackdrop: View {
    @EnvironmentObject private var activeFlowStore: ActiveFlowStore

    var body: some View {
        switch activeFlowStore.selectedMode {
        case .sprint, .adaptive:
            Color.orange.opacity(0.025)
        case .twentyFiveFive:
            Color.blue.opacity(0.025)
        case .fiftyTen:
            Color.indigo.opacity(0.035)
        }
    }
}

#Preview {
    FlowDashboardView(isVisible: true, isWindowVisible: true, areas: [],
                      cards: MacFlowDashboardCards(), onOpenTasks: { _ in })
        .environmentObject(ActiveFlowStore())
        .environmentObject(AppSettings())
        .modelContainer(for: [Area.self, Todo.self, FlowSession.self, FlowSegment.self, FlowBreak.self, Project.self], inMemory: true)
}

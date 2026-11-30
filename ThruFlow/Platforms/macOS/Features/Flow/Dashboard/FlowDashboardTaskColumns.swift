#if os(macOS)
import SwiftData
import SwiftUI

struct FlowDashboardTaskColumns: View {
    @Environment(\.modelContext) private var modelContext
    @State private var editingTodo: Todo?
    @State private var showsQuickComposer = false
    let cards: MacFlowDashboardCards
    let areas: [Area]
    let scrollsRows: Bool
    let isVisible: Bool
    let onOpenTasks: (TaskCalendarFilter) -> Void
    private let progressCalculator = TodoProgressCalculator()

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            DashboardTodoColumn(
                title: String(localized: "タスク"),
                systemImage: "checklist",
                todos: standardTodos,
                scrollsRows: scrollsRows,
                isLoading: cards.todoGroups == nil,
                showsPriority: true,
                progressText: progressText,
                onToggle: toggleTodo,
                onOpen: { editingTodo = $0 },
                onOpenSection: { onOpenTasks(.tasks) },
                addControl: AnyView(dashboardAddButton)
            )
            DashboardTodoColumn(
                title: String(localized: "習慣一覧"),
                systemImage: "repeat",
                todos: habitTodos,
                scrollsRows: scrollsRows,
                isLoading: cards.todoGroups == nil,
                progressText: progressText,
                onToggle: toggleTodo,
                onOpen: { editingTodo = $0 },
                onOpenSection: { onOpenTasks(.habits) }
            )

            if !niceTodos.isEmpty {
                DashboardTodoColumn(
                    title: String(localized: "ナイス"),
                    systemImage: "sparkles",
                    todos: niceTodos,
                    scrollsRows: scrollsRows,
                    progressText: progressText,
                    onToggle: toggleTodo,
                    onOpen: { editingTodo = $0 }
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .productContentFade(on: cards.todoGroups != nil)
        .sheet(item: $editingTodo) { TodoFormView(mode: .edit($0)) }
        .onChange(of: isVisible) { _, visible in
            if !visible {
                editingTodo = nil
                showsQuickComposer = false
            }
        }
    }

    private var standardTodos: [Todo] {
        cards.todoGroups?.standard ?? []
    }

    private var habitTodos: [Todo] {
        cards.todoGroups?.habits ?? []
    }

    private var niceTodos: [Todo] {
        cards.todoGroups?.nice ?? []
    }

    private var activeAreas: [Area] {
        areas
            .filter { !$0.isArchived }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var dashboardAddButton: some View {
        Button {
            showsQuickComposer = true
        } label: {
            Image(systemName: "plus")
        }
        .buttonStyle(.plain)
        .help(String(localized: "タスクを追加"))
        .accessibilityLabel(String(localized: "タスクを追加"))
        .popover(isPresented: $showsQuickComposer, arrowEdge: .top) {
            QuickTodoCreationPopover(areas: activeAreas)
        }
    }

    private func progressText(_ todo: Todo) -> String {
        progressCalculator.summary(
            measurement: todo.measurement,
            plannedAmount: todo.plannedAmount,
            actualProgress: todo.actualProgress,
            focusDurationSeconds: todo.focusDurationSeconds
        )
    }

    private func toggleTodo(_ todo: Todo) {
        guard todo.setManuallyCompleted(!todo.isCompleted) else { return }
        guard modelContext.saveReporting(.flowUpdate) else { return }
        if !todo.isArchived, !todo.isDeleted,
           todo.externalTaskLink?.completionChanges?.isEmpty == false {
            ConnectorUserActionCenter.taskCompletionCommitted(todoIDs: [todo.id], modelContext: modelContext)
        }
    }
}
#endif

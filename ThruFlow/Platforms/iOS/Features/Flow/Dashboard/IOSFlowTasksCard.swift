#if os(iOS)
import SwiftUI

struct IOSFlowTasksCard: View {
    @Bindable var cards: IOSFlowDashboardCards

    private var isLoading: Bool { cards.todoGroups == nil }
    private var todos: [Todo] {
        guard let groups = cards.todoGroups else { return [] }
        return cards.taskFilter.todos(in: groups)
    }
    let onAddTask: () -> Void
    let onOpenTasks: () -> Void
    let onEditTodo: (Todo) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(String(localized: "今日のタスク"), systemImage: "checklist")
                    .font(.headline)
                Spacer()
                Button(action: onAddTask) {
                    Image(systemName: "plus")
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "タスクを追加"))
                Button {
                    onOpenTasks()
                } label: {
                    Image(systemName: "arrow.up.right")
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "対象タスク"))
            }

            Picker(String(localized: "表示"), selection: $cards.taskFilter) {
                ForEach(IOSDashboardTaskFilter.allCases) { filter in
                    Text(verbatim: filter.label(for: cards.todoGroups)).tag(filter)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            VStack(alignment: .leading, spacing: 10) {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .frame(maxWidth: .infinity, minHeight: 90)
                } else if todos.isEmpty {
                    ContentUnavailableView(
                        String(localized: "今日の項目はありません"),
                        systemImage: "checkmark.circle"
                    )
                } else {
                    ForEach(todos) { todo in
                        IOSTaskRow(todo: todo, showsContextSubtitle: true) {
                            onEditTodo(todo)
                        }
                        if todo.id != todos.last?.id {
                            Divider()
                        }
                    }
                }
            }
            .productContentFade(on: !isLoading)
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 220, alignment: .topLeading)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 16))
    }
}

enum IOSDashboardTaskFilter: String, CaseIterable, Identifiable {
    case task
    case habit
    #if !THRUFLOW_LOCAL_BETA
    case nice
    #endif

    var id: String { rawValue }

    @MainActor
    func todos(in groups: FlowDashboardTodoGroups) -> [Todo] {
        switch self {
        case .task: groups.standard
        case .habit: groups.habits
        #if !THRUFLOW_LOCAL_BETA
        case .nice: groups.nice
        #endif
        }
    }

    @MainActor
    func label(for groups: FlowDashboardTodoGroups?) -> String {
        guard let groups else { return title }
        let items = todos(in: groups)
        guard !items.isEmpty else { return "\(title) 0" }
        let completed = items.lazy.filter { $0.isCompleted }.count
        return "\(title) \(completed)/\(items.count)"
    }

    var title: String {
        switch self {
        case .task: String(localized: "タスク")
        case .habit: String(localized: "習慣一覧")
        #if !THRUFLOW_LOCAL_BETA
        case .nice: String(localized: "ナイス")
        #endif
        }
    }
}
#endif

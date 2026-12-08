import SwiftData
import SwiftUI

struct IOSFlowMemoView: View {
    @Query(filter: #Predicate<Todo> { $0.deletedAt == nil }, sort: \Todo.updatedAt, order: .reverse)
    private var suggestionTodos: [Todo]

    @State private var memo = ""
    @State private var taskTitle: String
    @State private var selectedProject: Project?
    @State private var showsTaskTitleSuggestions = false
    @FocusState private var isTaskTitleFocused: Bool
    private let todo: Todo?

    // Intentional one-time draft: cancel never edits the persisted Task.
    init(isBreakMemo: Bool, isTaskSwitchMemo: Bool = false, todo: Todo?, cancel: @escaping () -> Void,
         submit: @escaping (String?, String?, Project?) -> Void) {
        self.isBreakMemo = isBreakMemo
        self.isTaskSwitchMemo = isTaskSwitchMemo
        self.todo = todo
        _taskTitle = State(initialValue: todo?.title ?? "")
        self.cancel = cancel
        self.submit = submit
    }

    let isBreakMemo: Bool
    let isTaskSwitchMemo: Bool
    let cancel: () -> Void
    let submit: (String?, String?, Project?) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(isTaskSwitchMemo ? String(localized: "メモ") : String(localized: "お疲れ様です。メモを追加しますか？"))
                        .font(.title2.bold())

                    if isTaskSwitchMemo {
                        Text(String(localized: "タスクを切り替える前にメモを残せます。入力中も現在のタスクの時間を記録します。"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if let todo {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(String(localized: "タスク名"))
                                .font(.subheadline.weight(.medium))
                            TextField(String(localized: "タスク名"), text: taskTitleInput)
                                .textFieldStyle(.roundedBorder)
                                .focused($isTaskTitleFocused)
                                .onChange(of: isTaskTitleFocused) { _, isFocused in
                                    showsTaskTitleSuggestions = isFocused
                                }
                                .overlay(alignment: .bottomLeading) {
                                    taskTitleSuggestions(excluding: todo.id)
                                        .alignmentGuide(.bottom) { $0[.top] - 6 }
                                }
                        }
                        .zIndex(1)
                    }
                    FlowMemoProjectPicker(todo: todo, selection: $selectedProject)
                        .pickerStyle(.menu)

                    Text(String(localized: "取り組んだこと"))
                        .font(.subheadline.weight(.medium))
                    TextField(String(localized: "何をしましたか"), text: $memo, axis: .vertical)
                        .lineLimit(5...9)
                        .padding(14)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))

                    HStack {
                        Button(String(localized: "キャンセル"), action: cancel)
                        Spacer()
                        Button(memoIsEmpty ? String(localized: "メモなしで送信") : String(localized: "メモを保存して続ける")) {
                            submit(memoIsEmpty ? nil : memo, todo != nil ? taskTitle : nil, selectedProject)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .padding(20)
            }
            .iosCenteredNavigationTitle(
                isTaskSwitchMemo ? String(localized: "メモ")
                    : isBreakMemo ? String(localized: "休憩") : String(localized: "Flow完了")
            )
        }
    }

    private var taskTitleInput: Binding<String> {
        Binding(
            get: { taskTitle },
            set: { newTitle in
                guard newTitle != taskTitle else { return }
                taskTitle = newTitle
                showsTaskTitleSuggestions = true
            }
        )
    }

    @ViewBuilder
    private func taskTitleSuggestions(excluding todoID: UUID) -> some View {
        if isTaskTitleFocused && showsTaskTitleSuggestions {
            let suggestions = TaskTitleSuggestionBuilder().suggestions(
                query: taskTitle,
                todos: suggestionTodos,
                areaID: todo?.area?.id,
                excludingTodoID: todoID,
                limit: 3,
                allowsEmptyQuery: true
            )
            if !suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(suggestions) { suggestion in
                        Button {
                            taskTitle = suggestion.title
                            showsTaskTitleSuggestions = false
                            isTaskTitleFocused = true
                        } label: {
                            Label(suggestion.title, systemImage: "clock.arrow.circlepath")
                                .font(.subheadline)
                                .lineLimit(2)
                                .padding(.horizontal, 12)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(Color.primary.opacity(0.09))
                        .allowsHitTesting(false)
                }
                .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
                .fixedSize(horizontal: false, vertical: true)
                .transition(.opacity)
            }
        }
    }

    private var memoIsEmpty: Bool {
        memo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

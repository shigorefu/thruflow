#if os(macOS)
import SwiftUI

/// Native popup presentation for choosing retrospective work without saving its record.
struct MacHistoryRecordTargetButton<Label: View>: View {
    let context: HistoryRecordContext
    let taskTodos: [Todo]
    let habitOptions: [HistoryHabitOption]
    let areas: [Area]
    let selectedTarget: HistoryRecordTarget?
    let selectedTitle: String
    let taskDay: Date
    let onSelect: (HistoryRecordTarget) -> Void
    @ViewBuilder let label: () -> Label

    @State private var showsTargetPicker = false
    @State private var showsTaskComposer = false
    @State private var presentsComposerAfterPicker = false
    @State private var composerPresentationTask: Task<Void, Never>?

    private var noTaskTarget: HistoryRecordTarget? {
        guard context == .flow,
              let area = DefaultAreas.existingTaskInbox(in: areas) ?? areas.first else {
            return nil
        }
        return .area(area.id)
    }

    var body: some View {
        Button {
            showsTargetPicker = true
        } label: {
            label()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(context.targetPickerLabel)
        .accessibilityValue(selectedTitle)
        .popover(isPresented: $showsTargetPicker, arrowEdge: .bottom) {
            HistoryRecordTargetPicker(
                context: context,
                taskTodos: taskTodos,
                habitOptions: habitOptions,
                areas: areas,
                selectedTarget: selectedTarget,
                noTaskTarget: noTaskTarget,
                onCreateTask: context == .flow ? presentTaskComposer : nil
            ) { target in
                onSelect(target)
                showsTargetPicker = false
            }
            .frame(width: 520, height: 460)
        }
        .popover(isPresented: $showsTaskComposer, arrowEdge: .trailing) {
            QuickTodoCreationPopover(
                areas: areas,
                scheduledDate: taskDay,
                showsQuickInputLegend: false,
                allowsDateSelection: false,
                isPresented: $showsTaskComposer
            ) { todo in
                onSelect(.todo(todo.id))
            }
        }
        .onChange(of: showsTargetPicker) { _, isPresented in
            guard !isPresented, presentsComposerAfterPicker else { return }
            presentsComposerAfterPicker = false
            composerPresentationTask?.cancel()
            composerPresentationTask = Task { @MainActor in
                await Task.yield()
                guard !Task.isCancelled else { return }
                showsTaskComposer = true
                composerPresentationTask = nil
            }
        }
        .onDisappear {
            composerPresentationTask?.cancel()
            composerPresentationTask = nil
            presentsComposerAfterPicker = false
        }
    }

    private func presentTaskComposer() {
        presentsComposerAfterPicker = true
        showsTargetPicker = false
    }
}
#endif

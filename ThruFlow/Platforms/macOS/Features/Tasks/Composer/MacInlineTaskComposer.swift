#if os(macOS)
import SwiftData
import SwiftUI

struct MacInlineTaskComposer: View {
    @Environment(\.calendar) private var calendar
    @Environment(\.appDayBoundary) private var dayBoundary
    @Environment(\.modelContext) private var modelContext

    let areas: [Area]
    let defaultSuggestionAreaID: UUID?
    let suggestionHistory: MacTaskSuggestionHistory
    @Binding var dateOption: QuickTodoDate
    let allowsSubmission: Bool

    @State private var title = ""
    @State private var areaID: UUID?
    @State private var project: Project?
    @State private var volume: QuickTodoVolume = .unspecified
    @State private var priority: TodoPriority = .medium
    @State private var isRoomIfPossible = false
    @State private var timeMinutes: Int?
    @State private var reminderEnabled = false
    @State private var hashtags: [String] = []
    @State private var validationMessage: String?

    var body: some View {
        MessengerTodoComposer(
            title: $title,
            selectedAreaID: $areaID,
            selectedProject: $project,
            volume: $volume,
            priority: $priority,
            isRoomIfPossible: $isRoomIfPossible,
            dateOption: $dateOption,
            timeMinutes: $timeMinutes,
            reminderEnabled: $reminderEnabled,
            hashtags: $hashtags,
            areas: areas,
            defaultSuggestionAreaID: defaultSuggestionAreaID,
            validationMessage: validationMessage,
            suggestionHistory: suggestionHistory,
            allowsSubmission: allowsSubmission,
            scrollsOptionsHorizontally: true,
            onSubmit: createInlineTodo
        )
    }

    private func createInlineTodo() -> Bool {
        let draft = TodoDraft(
            title: title,
            hashtags: hashtags,
            area: area(for: areaID),
            project: project,
            measurement: volume.measurement,
            priority: priority,
            isRoomIfPossible: priority == .low && isRoomIfPossible,
            plannedAmount: volume.plannedAmount,
            scheduledDate: dateOption.resolvedDate(
                calendar: calendar,
                dayBoundary: dayBoundary
            ),
            scheduledTimeMinutes: timeMinutes,
            reminderEnabled: reminderEnabled
        )
        do {
            let todo = try TaskEditingService().save(draft: draft, modelContext: modelContext)
            if todo.reminderEnabled { TaskReminderAuthorization.requestForUserAction() }
        } catch TaskEditingError.validation(let errors) {
            validationMessage = errors.map(\.localizedDescription).joined(separator: "\n")
            return false
        } catch {
            validationMessage = String(localized: "記録を保存できませんでした。")
            return false
        }

        title = ""
        hashtags = []
        timeMinutes = nil
        reminderEnabled = false
        if priority != .low {
            isRoomIfPossible = false
        }
        validationMessage = nil
        return true
    }

    private func area(for id: UUID?) -> Area? {
        guard let id else { return nil }
        return areas.first { $0.id == id }
    }
}
#endif

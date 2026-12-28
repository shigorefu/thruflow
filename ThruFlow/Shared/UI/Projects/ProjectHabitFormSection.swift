#if !os(watchOS)
import SwiftUI

struct ProjectHabitFormSection: View {
    @Binding var settings: ProjectHabitSettings

    var body: some View {
#if os(macOS)
        EditorSectionCard(title: String(localized: "プロジェクトの習慣")) {
            Toggle(String(localized: "習慣を設定"), isOn: $settings.isEnabled)
                .toggleStyle(.switch)
            explanation
        }
        if settings.isEnabled {
            EditorSectionCard(title: String(localized: "目標")) {
                HStack(spacing: 10) {
                    TextField("1", value: $settings.goalTarget, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 82)
                        .accessibilityLabel(String(localized: "目標値"))
                    unitPicker.labelsHidden().frame(maxWidth: 180)
                    Spacer(minLength: 0)
                }
                schedulePicker.pickerStyle(.segmented)
                .buttonBorderShape(.capsule)
                scheduleDetails
            }
            .transition(.opacity)
        }
#else
        Section {
            Toggle(String(localized: "習慣を設定"), isOn: $settings.isEnabled)
        } header: {
            Text(String(localized: "プロジェクトの習慣"))
        } footer: {
            explanation
        }
        if settings.isEnabled {
            Section(String(localized: "目標")) {
                Stepper(value: $settings.goalTarget, in: 1...999) {
                    Text("\(String(localized: "目標値")): \(settings.goalTarget)")
                }
                unitPicker
                schedulePicker
                scheduleDetails
            }
        }
#endif
    }

    private var explanation: some View {
        Text(String(localized: "設定したスケジュールに合わせて、このプロジェクトの習慣タスクを自動で作成します。"))
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var unitPicker: some View {
        Picker(String(localized: "単位"), selection: $settings.goalUnit) {
            ForEach(GoalUnit.allCases) { Text($0.displayName).tag($0) }
        }
    }

    private var schedulePicker: some View {
        Picker(String(localized: "頻度"), selection: $settings.goalSchedule) {
            ForEach(GoalScheduleKind.allCases) { Text($0.displayName).tag($0) }
        }
    }

    @ViewBuilder
    private var scheduleDetails: some View {
        if settings.goalSchedule == .everyDay {
            Text(String(localized: "毎日この目標を達成します。"))
                .font(.footnote).foregroundStyle(.secondary)
        } else {
            if settings.goalSchedule == .weeklyCount {
                WeeklyFrequencySlider(value: $settings.weeklyTargetCount)
                    .frame(maxWidth: 260)
                    .padding(.horizontal, 8)
                HabitRestDaysPicker(
                    value: minimumRestDaysBinding,
                    validationErrors: AreaValidator().validate(settings.validationDraft)
                )
            }
            VStack(alignment: .leading, spacing: 10) {
                Text(settings.goalSchedule == .weekdays
                     ? String(localized: "取り組む曜日") : String(localized: "任意: 曜日も選べます"))
                    .font(.footnote).foregroundStyle(.secondary)
                WeekdayButtons(mask: Binding(
                    get: { settings.weekdayMask ?? 0 },
                    set: { settings.weekdayMask = $0 }
                ))
            }
        }
    }

    private var minimumRestDaysBinding: Binding<Int> {
        Binding(
            get: { settings.minimumRestDays ?? 0 },
            set: { settings.minimumRestDays = $0 }
        )
    }
}

/// Each day is an independent system toggle. Wrap before shrinking its label.
struct WeekdayButtons: View {
    @Binding var mask: Int

    var body: some View {
        let days = GoalWeekday.allCases
        ViewThatFits(in: .horizontal) {
            row(days[...]).fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 6) {
                row(days.prefix(4))
                row(days.dropFirst(4))
            }
        }
        .toggleStyle(.button)
        .buttonStyle(.bordered)
#if os(macOS)
        .buttonBorderShape(.capsule)
#endif
    }

    private func row(_ days: ArraySlice<GoalWeekday>) -> some View {
        HStack(spacing: 4) {
            ForEach(days) { day in
                Toggle(isOn: selection(for: day)) {
                    Text(day.displayName)
                        .lineLimit(1)
#if os(macOS)
                        .frame(minWidth: 20, minHeight: 22)
#else
                        .font(.caption)
                        .frame(minWidth: 24, minHeight: 34)
#endif
                }
                .accessibilityLabel(day.displayName)
            }
        }
    }

    private func selection(for day: GoalWeekday) -> Binding<Bool> {
        Binding(
            get: { mask & day.rawValue != 0 },
            set: { mask = $0 ? mask | day.rawValue : mask & ~day.rawValue }
        )
    }
}
#endif

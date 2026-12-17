#if os(macOS) || os(iOS)
import SwiftUI

struct AppVersionFooter: View {
    var body: some View {
        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
            Text(verbatim: version)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
        }
    }
}

struct AppearanceSettingsSection: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Section(String(localized: "外観")) {
            Picker(String(localized: "テーマ"), selection: $settings.appearance) {
                Text(String(localized: "システム設定に合わせる")).tag(AppAppearance.system)
                Text(String(localized: "ライト")).tag(AppAppearance.light)
                Text(String(localized: "ダーク")).tag(AppAppearance.dark)
            }
        }
    }
}

struct LanguageSettingsSection: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Section(String(localized: "言語")) {
            Picker(String(localized: "言語"), selection: $settings.languageCode) {
                ForEach(languageOptions, id: \.code) { option in
                    Text(option.name).tag(option.code)
                }
            }

            ChineseTranslationNotice(languageCode: settings.languageCode)

            if settings.requiresRestartForLanguage {
                Label(String(localized: "言語はアプリの再起動後に適用されます"), systemImage: "arrow.clockwise")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var languageOptions: [(code: String, name: String)] {
        let uniqueCodes = settings.availableLanguageCodes().sorted { lhs, rhs in
            languageName(for: lhs).localizedStandardCompare(languageName(for: rhs)) == .orderedAscending
        }

        return [(AppSettings.systemLanguageCode, String(localized: "システム設定に合わせる"))] +
            uniqueCodes.map { ($0, languageName(for: $0)) }
    }

    private func languageName(for code: String) -> String {
        Locale.autoupdatingCurrent.localizedString(forIdentifier: code) ?? code
    }
}

struct CalendarSettingsSection: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Section(String(localized: "カレンダー")) {
            Picker(String(localized: "週の開始日"), selection: $settings.weekStart) {
                Text(String(localized: "システム設定に合わせる")).tag(AppWeekStart.system)
                Text(String(localized: "日曜日")).tag(AppWeekStart.sunday)
                Text(String(localized: "月曜日")).tag(AppWeekStart.monday)
                Text(String(localized: "土曜日")).tag(AppWeekStart.saturday)
            }

            Picker(String(localized: "新しい日の開始"), selection: $settings.dayStartHour) {
                ForEach(0..<24, id: \.self) { hour in
                    Text(settings.dayStartLabel(for: hour)).tag(hour)
                }
            }

            Text(String(localized: "設定した時刻までは前日のタスクとFlowとして扱います"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

struct TimeSettingsSection: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Section(String(localized: "時刻")) {
            Picker(String(localized: "時刻表示"), selection: $settings.clockFormat) {
                Text(String(localized: "システム設定に合わせる")).tag(AppClockFormat.system)
                Text(String(localized: "12時間制")).tag(AppClockFormat.twelveHour)
                Text(String(localized: "24時間制")).tag(AppClockFormat.twentyFourHour)
            }
        }
    }
}

struct TimelineSettingsSection: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Section(String(localized: "タイムライン")) {
            Toggle(
                String(localized: "終了予定まで表示"),
                isOn: $settings.showsTimelinePlannedEnd
            )
            Text(String(localized: "集中の終了予定までを薄く表示します。オフの場合と休憩中は、経過した時間だけを表示します。"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

struct TaskSettingsSection: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Section(String(localized: "タスク")) {
            Toggle(String(localized: "クイック入力のヒントを表示"), isOn: $settings.showsTaskQuickInputLegend)
        }
    }
}
#endif

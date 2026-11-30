import SwiftUI

struct IOSSettingsView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            AppearanceSettingsSection()
            LanguageSettingsSection()
            CalendarSettingsSection()
            TimeSettingsSection()
            TimelineSettingsSection()
            TaskSettingsSection()
            NotificationSettingsSection()
            CloudSyncSettingsSection()
            IOSSettingsGuideSection()
            SupportSettingsSection()
            IOSAppDataSettingsSection()
        }
        .iosCenteredNavigationTitle(String(localized: "設定"))
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(String(localized: "完了")) { dismiss() }
            }
        }
    }
}

private struct IOSSettingsGuideSection: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var onboarding: OnboardingStore

    var body: some View {
        Section(String(localized: "ヘルプ")) {
            Button {
                dismiss()
                Task { @MainActor in
                    await Task.yield()
                    onboarding.presentReplay()
                }
            } label: {
                Label(String(localized: "使い方を見る"), systemImage: "sparkles.rectangle.stack")
            }
        }
    }
}

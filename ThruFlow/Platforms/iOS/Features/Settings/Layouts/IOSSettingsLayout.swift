#if os(iOS)
import SwiftUI

/// Settings use the same native form arrangement at compact and regular widths.
struct IOSSettingsLayout: View {
    let onDone: () -> Void
    let onReplayGuide: () -> Void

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
            Section(String(localized: "ヘルプ")) {
                Button(action: onReplayGuide) {
                    Label(String(localized: "使い方を見る"), systemImage: "sparkles.rectangle.stack")
                }
            }
            SupportSettingsSection()
            IOSAppDataSettingsSection()
            AppVersionFooter()
        }
        .iosCenteredNavigationTitle(String(localized: "設定"))
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(String(localized: "完了"), action: onDone)
            }
        }
    }
}
#endif

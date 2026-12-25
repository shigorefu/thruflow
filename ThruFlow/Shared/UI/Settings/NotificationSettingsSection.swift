import SwiftUI

struct NotificationSettingsSection: View {
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject private var delivery = NotificationDeliveryRuntime.shared

    var body: some View {
        Section(String(localized: "通知")) {
#if THRUFLOW_LOCAL_BETA
            TimerFeedbackToggle()
            Toggle(String(localized: "ThruFlowの通知サーバーを使用"), isOn: .constant(false))
                .disabled(true)
                .accessibilityIdentifier("settings.server-notifications")
#else
            Toggle(
                String(localized: "ThruFlowの通知サーバーを使用"),
                isOn: Binding(
                    get: { settings.serverNotificationsEnabled },
                    set: { enabled in
                        settings.serverNotificationsEnabled = enabled
                        if NotificationDeliveryRuntime.isEnabled {
                            delivery.setRemoteEnabled(enabled)
                        }
                    }
                )
            )
            .accessibilityIdentifier("settings.server-notifications")

            Text(String(localized: "オフにすると、この端末で通知を予約します。オンにすると、通知はサーバーからのみ届きます。オフライン中は通知が届かなかったり、変更前の予定で届いたりすることがあります。iCloud同期とコネクタの設定は変わりません。"))
                .font(.caption)
                .foregroundStyle(.secondary)

            if !settings.serverNotificationsEnabled {
                Text(String(localized: "サーバーで予約済みの通知は、オフライン中や送信済みの場合、届くことがあります。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if delivery.revocationUnconfirmed {
                Label(
                    String(localized: "サーバー上の通知予約の削除を確認できません"),
                    systemImage: "exclamationmark.triangle"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
#endif
        }
    }
}

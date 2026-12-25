#if os(iOS)
import SwiftData
import SwiftUI

struct IOSAppDataSettingsSection: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var activeFlowStore: ActiveFlowStore
    @EnvironmentObject private var onboarding: OnboardingStore
    @State private var showsResetConfirmation = false
    @State private var isResetting = false
    @State private var resetStatus: IOSAppResetStatus?

    private var hasActiveFlow: Bool { activeFlowStore.timerState != nil }

    var body: some View {
        Section(String(localized: "データ")) {
            Button(role: .destructive) {
                showsResetConfirmation = true
            } label: {
                Label(String(localized: "アプリのデータをリセット"), systemImage: "arrow.counterclockwise")
            }
            .accessibilityIdentifier("settings.reset-app-data")
            .disabled(isResetting || hasActiveFlow)

            if isResetting {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(String(localized: "アプリのデータをリセットしています…"))
                }
                .foregroundStyle(.secondary)
            } else if hasActiveFlow {
                Label(
                    String(localized: "リセットする前に、現在のFlowを終了してください。"),
                    systemImage: "timer"
                )
                .foregroundStyle(.secondary)
            } else if let resetStatus {
                Label(resetStatus.message, systemImage: resetStatus.symbolName)
                    .foregroundStyle(resetStatus.isError ? Color.red : Color.secondary)
            }

            Text(String(localized: "タスク、分野、集中履歴、メモがすべて削除されます。設定は残ります。"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .alert(
            String(localized: "アプリのデータをリセットしますか？"),
            isPresented: $showsResetConfirmation
        ) {
            Button(String(localized: "キャンセル"), role: .cancel) {}
            Button(String(localized: "リセット"), role: .destructive) {
                resetAppData()
            }
        } message: {
#if THRUFLOW_LOCAL_BETA
            Text(BetaStorage.usesServer
                 ? String(localized: "テストサーバ上のすべてのデータを削除します。元のデータと設定は変更されません。")
                 : String(localized: "この端末のテスト用データをすべて削除します。元のデータと設定は変更されません。"))
#else
            Text(String(localized: "タスク、分野、集中履歴、メモが、iCloudで同期しているすべての端末から削除されます。この端末の設定は残ります。この操作は取り消せません。"))
#endif
        }
    }

    private func resetAppData() {
        guard !isResetting else { return }
        isResetting = true
        resetStatus = nil
        let resetActor = AppDataResetActor(modelContainer: modelContext.container)

        Task {
            do {
                _ = try await resetActor.reset()
                activeFlowStore.resetAfterApplicationDataReset()
                dismiss()
                await Task.yield()
                onboarding.presentAfterApplicationDataReset()
            } catch AppDataResetError.activeFlowExists {
                resetStatus = .activeFlow
            } catch {
                resetStatus = .failure
            }
            isResetting = false
        }
    }
}

private enum IOSAppResetStatus {
    case activeFlow
    case failure

    var message: String {
        switch self {
        case .activeFlow: String(localized: "リセットする前に、現在のFlowを終了してください。")
        case .failure: String(localized: "アプリのデータをリセットできませんでした")
        }
    }

    var symbolName: String {
        switch self {
        case .activeFlow: "timer"
        case .failure: "exclamationmark.triangle"
        }
    }

    var isError: Bool {
        self == .failure
    }
}
#endif

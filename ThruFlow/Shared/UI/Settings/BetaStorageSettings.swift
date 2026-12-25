#if THRUFLOW_LOCAL_BETA
import SwiftUI
import SwiftData

struct BetaStoragePicker: View {
    @AppStorage(BetaStorage.preference, store: .standard) private var server = false
    var body: some View {
        Picker(String(localized: "データの保存先"), selection: $server) {
            Text(String(localized: "ローカルモード")).tag(false)
            Text(String(localized: "通常モード")).tag(true).disabled(!BetaStorage.configured)
        }
        #if os(watchOS)
        .pickerStyle(.inline)
        #else
        .pickerStyle(.menu)
        #endif
        if server != BetaStorage.usesServer {
            Text(String(localized: "変更はアプリの再起動後に反映されます。")).font(.caption)
        }
        Text(String(localized: "テストサーバには専用の空のデータベースを使用します。コピーは送信されません。"))
            .font(.caption).foregroundStyle(.secondary)
    }
}

private struct BetaWorkspaceGate: ViewModifier {
    let container: ModelContainer
    @ObservedObject private var session = BetaWorkspaceSession.shared

    @ViewBuilder
    func body(content: Content) -> some View {
        if !BetaStorage.usesServer {
            content
        } else if let failure = session.failure {
            Form {
                Text(failure)
                BetaStoragePicker()
                Button(String(localized: "再試行")) { Task { await session.retry(container) } }
            }
        } else if session.ready {
            content
        } else {
            ProgressView().task { await session.connect(container) }
        }
    }
}

extension View {
    func betaWorkspace(_ container: ModelContainer) -> some View {
        modifier(BetaWorkspaceGate(container: container))
    }
}
#endif

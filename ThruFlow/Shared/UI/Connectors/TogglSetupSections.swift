#if os(macOS) || os(iOS)
import SwiftData
import SwiftUI

struct TogglConnectorRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var store: TogglExportStore

    var body: some View {
        let message = store.errorMessage ?? store.syncErrorMessage

        VStack(alignment: .leading, spacing: 4) {
            ConnectorProviderRow(provider: .toggl, connection: store.configuration.map {
                ConnectorConnection(provider: .toggl, account: $0.account)
            })
            if let message {
                Text(verbatim: message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("connectors.toggl.error")
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: message != nil)
    }
}

struct TogglActivationToggle: View {
    @Environment(\.modelContext) private var modelContext
    @ObservedObject var store: TogglExportStore

    var body: some View {
        Toggle(isOn: Binding(
            get: { store.configuration?.isEnabled == true },
            set: { enabled in
                Task {
                    do {
                        try await store.setEnabled(enabled)
                        if enabled { store.requestUserSync(modelContainer: modelContext.container) }
                    } catch {
                        store.errorMessage = error.localizedDescription
                    }
                }
            }
        )) {
            Text(String(localized: "集中時間を自動送信"))
        }
        .toggleStyle(.switch)
        .disabled(store.isBusy || store.configuration?.workspaceID == nil || store.configuration?.areaProjects.isEmpty != false)
        .accessibilityIdentifier("connectors.enabled.toggl")
    }
}

struct TogglSetupSections: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.modelContext) private var modelContext
    @ObservedObject var store: TogglExportStore
    let areas: [Area]
    @State private var token = ""
    @State private var workspaceID: Int64 = 0
    @State private var mappings: [String: Int64] = [:]
    @State private var retryJob: TogglExportJob?
    @State private var showsDisconnect = false

    private var keychainExplanation: String {
#if os(macOS)
        String(localized: "Toggl Trackへの接続には、APIトークン（接続用のキー）を使います。プロジェクトの取得と集中時間の送信に必要です。\n\nトークンは、このMacのKeychain（Appleの安全な保管場所）に保存します。読み取りや保存の際、macOSが許可やMacのログインパスワードを求めることがあります。他のアプリのパスワードへのアクセスを求めるものではありません。")
#else
        String(localized: "Toggl Trackへの接続には、APIトークン（接続用のキー）を使います。プロジェクトの取得と集中時間の送信に必要です。\n\nトークンは、この端末のKeychain（Appleの安全な保管場所）に保存します。iCloudには同期せず、Togglとの通信に使います。")
#endif
    }

    private var projects: [TogglProject] { store.projects.filter { $0.workspace_id == workspaceID } }
    private var activeAreas: [Area] { areas.filter { !$0.isArchived } }
    private var activeMappings: [String: Int64] {
        let activeIDs = Set(activeAreas.map { $0.id.uuidString })
        return mappings.filter { activeIDs.contains($0.key) }
    }
    private var hasUnsavedChanges: Bool {
        guard let configuration = store.configuration else { return false }
        let activeIDs = Set(activeAreas.map { $0.id.uuidString })
        let savedMappings = configuration.areaProjects.filter { activeIDs.contains($0.key) }
        return workspaceID != (configuration.workspaceID ?? 0)
            || activeMappings != savedMappings
    }

    var body: some View {
        let result = hasUnsavedChanges ? nil : store.lastSyncResult

        Group {
            Section {
                TogglConnectorRow(store: store)
                if let configuration = store.configuration {
                    Label {
                        Text(configuration.isEnabled
                             ? String(localized: "自動送信は有効です")
                             : String(localized: "接続済みですが、集中時間の自動送信は停止中です。"))
                    } icon: {
                        Image(systemName: configuration.isEnabled ? "checkmark.circle" : "pause.circle")
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                if store.configuration == nil {
                    Text(keychainExplanation)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                SecureField(String(localized: "APIトークン"), text: $token)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("connectors.toggl.token")
                Link(String(localized: "APIトークンを取得"), destination: URL(string: "https://track.toggl.com/profile")!)
                Button(store.configuration == nil ? String(localized: "接続") : String(localized: "再接続")) {
                    Task {
                        await store.connect(token: token)
                        if store.errorMessage == nil { token = ""; restore() }
                    }
                }
                .disabled(store.isBusy || token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("connectors.toggl.connect")
            }

            if let configuration = store.configuration {
                Section {
                    Button {
                        Task { await store.loadOptions(); restore() }
                    } label: {
                        Label(String(localized: "選択肢を再読み込み"), systemImage: "arrow.clockwise")
                    }
                    .disabled(store.isBusy)
                    Picker(String(localized: "ワークスペース"), selection: Binding(
                        get: { workspaceID }, set: { workspaceID = $0; mappings = [:] }
                    )) {
                        Text(String(localized: "選択")).tag(Int64(0))
                        ForEach(store.workspaces) { Text($0.name).tag($0.id) }
                    }
                    .disabled(store.isBusy)
                    ConnectorMappingColumnHeaders(destination: String(localized: "プロジェクト"))
                    ForEach(activeAreas) { area in
                        ConnectorAreaMappingRow(area: area) {
                            Picker(area.name, selection: Binding(
                                get: { mappings[area.id.uuidString] ?? 0 },
                                set: { if $0 == 0 { mappings.removeValue(forKey: area.id.uuidString) } else { mappings[area.id.uuidString] = $0 } }
                            )) {
                                Text(String(localized: "送信しない")).tag(Int64(0))
                                ForEach(projects) { Text($0.name).tag($0.id) }
                            }
                            .labelsHidden()
                            .disabled(store.isBusy)
                        }
                    }
                    TogglActivationToggle(store: store)
                        .disabled(hasUnsavedChanges)
                    if hasUnsavedChanges {
                        Text(String(localized: "変更はまだ保存されていません。「設定を保存」を押すと反映されます。"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Button(String(localized: "設定を保存")) {
                        Task {
                            do {
                                try await store.configure(workspaceID: workspaceID, areaProjects: activeMappings, enabled: configuration.isEnabled)
                            } catch { store.errorMessage = error.localizedDescription }
                        }
                    }
                    .disabled(store.isBusy || workspaceID == 0 || activeMappings.isEmpty)
                    .accessibilityIdentifier("connectors.toggl.save")
                } header: {
                    Text(String(localized: "分野とプロジェクト"))
                } footer: {
                    Text(String(localized: "有効化後にこの端末で開始したフローを送信します。休憩・過去の記録・他の端末で開始したフローは含みません。"))
                }

                Section {
                    if configuration.isEnabled {
                        Text(String(localized: "送信待ち：\(store.pendingJobs.count)件"))
                    }
                    Group {
                        if let result {
                            Text(result.localizedDescription)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .transition(.opacity)
                        }
                        if let date = configuration.lastSyncedAt {
                            LabeledContent(String(localized: "最終送信"), value: date.formatted(date: .abbreviated, time: .shortened))
                                .transition(.opacity)
                        }
                    }
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: result != nil)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: configuration.lastSyncedAt != nil)
                    Button(String(localized: "今すぐ送信")) {
                        Task { await store.synchronize(modelContext: modelContext) }
                    }
                    .disabled(store.isBusy || !configuration.isEnabled || hasUnsavedChanges)
                    ForEach(store.pendingJobs.filter(\.uncertain)) { job in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(job.payload.description).font(.headline)
                            Text(String(localized: "送信結果の確認待ち"))
                                .font(.caption).foregroundStyle(.secondary)
                            Button(String(localized: "記録がない場合に再送…")) { retryJob = job }
                                .disabled(store.isBusy)
                        }
                    }
                    Link(String(localized: "Toggl Trackで確認"), destination: URL(string: "https://track.toggl.com/timer")!)
                } footer: {
                    Text(String(localized: "送信済みの記録は再送しません。ThruFlowでの後からの編集・削除はTogglに反映されません。"))
                }

                Section {
                    Button(String(localized: "接続を解除"), role: .destructive) { showsDisconnect = true }
                        .disabled(store.isBusy)
                }
            }

            if store.isBusy { Section { ProgressView().accessibilityLabel(String(localized: "接続を更新しています…")) } }
        }
        .task {
            await store.loadLocalState()
            restore()
        }
        .confirmationDialog(String(localized: "接続を解除しますか？"), isPresented: $showsDisconnect) {
            Button(String(localized: "接続を解除"), role: .destructive) {
                Task {
                    do { try await store.disconnect(); token = "" }
                    catch { store.errorMessage = error.localizedDescription }
                }
            }
        } message: {
            Text(String(localized: "ThruFlowとTogglの記録は残ります。自動送信を停止します。"))
        }
        .confirmationDialog(String(localized: "同じ記録がTogglにないことを確認しましたか？"), isPresented: Binding(
            get: { retryJob != nil }, set: { if !$0 { retryJob = nil } }
        )) {
            if let job = retryJob {
                Button(String(localized: "再送を許可")) {
                    Task {
                        do {
                            try await store.allowRetry(jobID: job.id)
                            await store.synchronize(modelContext: modelContext)
                        } catch { store.errorMessage = error.localizedDescription }
                    }
                    retryJob = nil
                }
            }
        } message: {
            Text(String(localized: "すでに送信されている場合は重複します。まずTogglの記録を確認してください。"))
        }
    }

    private func restore() {
        workspaceID = store.configuration?.workspaceID ?? 0
        mappings = store.configuration?.areaProjects ?? [:]
    }
}
#endif

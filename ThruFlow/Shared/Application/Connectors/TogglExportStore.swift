#if os(macOS) || os(iOS)
import Combine
import Foundation
import SwiftData

@MainActor final class TogglExportStore: ObservableObject {
    @Published private(set) var state = TogglExportState()
    @Published private(set) var workspaces: [TogglWorkspace] = []
    @Published private(set) var projects: [TogglProject] = []
    @Published private(set) var isBusy = false
    @Published var errorMessage: String?
    @Published private(set) var syncErrorMessage: String?
    @Published private(set) var lastSyncResult: TogglSyncResult?
    private let credentials: any ConnectorCredentialStorage
    private let storage: (any TogglExportStorage)?
    private let fileStorage: TogglBackgroundFileStorage?
    private var isLoaded = false
    private var loadTask: Task<TogglExportState, Error>?
    private var syncTask: Task<Void, Never>?
    private var pendingSync: (ModelContainer, Date)?
    private var idleWaiters: [CheckedContinuation<Void, Never>] = []
    private let factory: (String) -> any TogglTrackClientProtocol
    private let resolveDeviceID: @MainActor () -> String?
    private let authorizeDeviceID: @MainActor () -> String?
    private var deviceID: String? { resolveDeviceID() }
    private var sessionToken: String?
    private var storageFailed = false
    private var retryNotBefore = Date.distantPast

    var configuration: TogglConfiguration? { state.configuration }
    var pendingJobs: [TogglExportJob] {
        guard configuration?.isEnabled == true, let deviceID else { return [] }
        return pendingJobs(for: deviceID)
    }

    private func pendingJobs(for deviceID: String) -> [TogglExportJob] {
        state.jobs.filter { $0.accountID == configuration?.account.id && $0.deviceID == deviceID && $0.remoteID == nil && !$0.isCancelled }
    }

    init(credentials: (any ConnectorCredentialStorage)? = nil, storage: (any TogglExportStorage)? = nil,
         deviceID: @autoclosure @escaping @MainActor () -> String? = FlowRecordingDevice.id,
         authorizeDeviceID: @escaping @MainActor () -> String? = { FlowRecordingDevice.resolve(allowInteraction: true) }, factory: ((String) -> any TogglTrackClientProtocol)? = nil) {
        let process = ProcessInfo.processInfo
        let isolated = ScreenshotMode.isEnabled() || process.arguments.contains("--uitesting") || process.arguments.contains("--demo-data") ||
            process.arguments.contains("--onboarding-preview") || process.environment["XCTestConfigurationFilePath"] != nil ||
            process.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
        self.credentials = credentials ?? (isolated ? InMemoryConnectorCredentials() : ConnectorKeychain())
        if let file = storage as? TogglFileStorage {
            self.storage = nil
            fileStorage = TogglBackgroundFileStorage(url: file.url)
        } else if let storage {
            self.storage = storage
            fileStorage = nil
        } else if isolated {
            self.storage = TogglMemoryStorage()
            fileStorage = nil
        } else {
            self.storage = nil
            fileStorage = TogglBackgroundFileStorage()
        }
        self.factory = factory ?? { TogglTrackClient(token: $0) }
        self.resolveDeviceID = deviceID
        self.authorizeDeviceID = authorizeDeviceID
        // Only injected in-memory/test adapters load synchronously.
        if let storage = self.storage {
            do { state = try storage.load(); isLoaded = true }
            catch { storageFailed = true; errorMessage = TogglError.storage.localizedDescription }
        }
    }

    func connect(token: String) async {
        guard begin() else { return }
        defer { finish() }
        do {
            try await ensureLoaded()
            let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty, !token.hasPrefix("toggl_sk_") else { throw TogglError.credentials }
            let client = factory(token)
            let account = try await client.account()
            let spaces = try await client.workspaces()
            let projects = try await client.projects()
            try Task.checkCancellation()
            // Only an explicit connection may authorize the recording identity.
            try prepareRecordingIdentity()
            let oldCredentials = try credentials.read(for: .toggl)
            try credentials.save(ConnectorCredentials(accessToken: token), for: .toggl)
            var updated = state
            if updated.configuration?.account.id != account.id {
                updated.configuration = TogglConfiguration(account: account)
            }
            do { try await persist(updated) }
            catch {
                if let oldCredentials { try? credentials.save(oldCredentials, for: .toggl) }
                else { try? credentials.remove(for: .toggl) }
                throw error
            }
            sessionToken = token
            syncErrorMessage = nil
            workspaces = spaces
            self.projects = projects
        } catch { present(error) }
    }

    func loadOptions() async {
        guard begin() else { return }
        defer { finish() }
        do {
            try await ensureLoaded()
            let client = try client()
            try await checkAccount(client)
            workspaces = try await client.workspaces()
            projects = try await client.projects()
        } catch { present(error) }
    }

    func configure(workspaceID: Int64, areaProjects: [String: Int64], enabled: Bool, now: Date = .now) async throws {
        try await ensureLoaded()
        guard !isBusy, !storageFailed, var config = configuration else { throw TogglError.configuration }
        guard workspaces.contains(where: { $0.id == workspaceID }), !areaProjects.isEmpty,
              areaProjects.values.allSatisfy({ id in projects.contains { $0.id == id && $0.workspace_id == workspaceID && $0.active } }) else {
            throw TogglError.configuration
        }
        isBusy = true
        defer { finish() }
        let authorizedToken = try updateEnabled(enabled, configuration: &config, now: now)
        config.workspaceID = workspaceID
        config.areaProjects = areaProjects
        var updated = state
        updated.configuration = config
        try await persist(updated)
        if !enabled || authorizedToken != nil { sessionToken = authorizedToken }
        lastSyncResult = nil
    }

    func setEnabled(_ enabled: Bool, now: Date = .now) async throws {
        try await ensureLoaded()
        guard !isBusy, !storageFailed, var config = configuration else { throw TogglError.configuration }
        guard enabled != config.isEnabled else { return }
        if enabled {
            guard config.workspaceID != nil, !config.areaProjects.isEmpty else { throw TogglError.configuration }
        }
        isBusy = true
        defer { finish() }
        let authorizedToken = try updateEnabled(enabled, configuration: &config, now: now)
        var updated = state
        updated.configuration = config
        try await persist(updated)
        sessionToken = authorizedToken
        errorMessage = nil
        syncErrorMessage = nil
        lastSyncResult = nil
    }

    private func updateEnabled(_ enabled: Bool, configuration: inout TogglConfiguration, now: Date) throws -> String? {
        var token: String?
        if enabled && !configuration.isEnabled {
            token = try ConnectorKeychainInteraction.$allowed.withValue(true) {
                guard let token = try credentials.read(for: .toggl)?.accessToken else { throw TogglError.credentials }
                try prepareRecordingIdentity()
                return token
            }
            configuration.enabledAt = now
        }
        configuration.isEnabled = enabled
        return token
    }

    func disconnect() async throws {
        try await ensureLoaded()
        guard !isBusy, !storageFailed else { throw ConnectorStoreError.busy }
        // Keep a disabled configuration if silent credential removal fails.
        if configuration?.isEnabled == true { try await setEnabled(false) }
        guard begin() else { throw ConnectorStoreError.busy }
        defer { finish() }
        try ConnectorKeychainInteraction.$allowed.withValue(false) {
            try credentials.remove(for: .toggl)
        }
        var updated = state
        updated.configuration = nil
        try await persist(updated)
        sessionToken = nil
        workspaces = []
        projects = []
        errorMessage = nil
        syncErrorMessage = nil
        lastSyncResult = nil
    }

    func allowRetry(jobID: String) async throws {
        try await ensureLoaded()
        guard !isBusy, !storageFailed, configuration?.isEnabled == true,
              let index = state.jobs.firstIndex(where: { $0.id == jobID && $0.accountID == configuration?.account.id && $0.deviceID == deviceID && $0.remoteID == nil && !$0.isCancelled }) else { return }
        isBusy = true
        defer { finish() }
        var updated = state
        updated.jobs[index].uncertain = false
        try await persist(updated)
    }

    /// Local configuration is loaded only after opening Toggl or a related action.
    func loadLocalState() async {
        do { try await ensureLoaded() }
        catch { present(error) }
    }

    func requestUserSync(modelContainer: ModelContainer) {
        Task { await synchronizeAfterUserAction(modelContainer: modelContainer) }
    }

    func synchronizeAfterUserAction(modelContainer: ModelContainer) async {
        guard !modelContainer.mainContext.hasChanges else { present(ConnectorStoreError.busy); return }
        await enqueueSync(container: modelContainer, now: .now)
    }

    private func enqueueSync(container: ModelContainer, now: Date) async {
        pendingSync = (container, now)
        if let syncTask { await syncTask.value; return }
        let task = Task { [weak self] in
            guard let self else { return }
            await ConnectorKeychainInteraction.$allowed.withValue(false) {
                while let (container, now) = self.pendingSync {
                    self.pendingSync = nil
                    while self.isBusy {
                        await withCheckedContinuation { self.idleWaiters.append($0) }
                    }
                    await self.synchronizePass(container: container, now: now)
                }
            }
            self.syncTask = nil
        }
        syncTask = task
        await task.value
    }

    func synchronize(modelContext: ModelContext, now: Date = .now) async {
        guard !modelContext.hasChanges else { present(ConnectorStoreError.busy); return }
        await enqueueSync(container: modelContext.container, now: now)
    }

    private func synchronizePass(container: ModelContainer, now: Date) async {
        guard !container.mainContext.hasChanges else { present(ConnectorStoreError.busy); return }
        guard Date.now >= retryNotBefore else {
            present(TogglError.rateLimited(retryNotBefore.timeIntervalSinceNow))
            return
        }
        do { try await ensureLoaded() }
        catch { present(error); return }
        while isBusy {
            await withCheckedContinuation { idleWaiters.append($0) }
        }
        guard !container.mainContext.hasChanges else { present(ConnectorStoreError.busy); return }
        guard configuration?.isEnabled == true, let config = configuration, begin() else { return }
        defer { finish() }
        do {
            guard let deviceID else { throw TogglError.recordingIdentity }
            let capturedSessions = Set(state.jobs.filter { $0.accountID == config.account.id }.map(\.sessionID))
            let candidates = try await TogglExportDataActor.candidates(
                container: container, configuration: config, deviceID: deviceID,
                capturedSessionIDs: capturedSessions, now: now
            )
            try Task.checkCancellation()
            if !candidates.isEmpty {
                var updated = state
                updated.jobs += candidates
                // Durable outbox is written before any network operation.
                try await persist(updated)
            }
            let jobs = pendingJobs(for: deviceID)
            guard !jobs.isEmpty else {
                syncErrorMessage = nil
                lastSyncResult = .noNewEntries
                return
            }
            var deliveredCount = 0
            let client = try client()
            try await checkAccount(client)
            for job in jobs {
                try Task.checkCancellation()
                guard let index = state.jobs.firstIndex(where: { $0.id == job.id }) else { continue }
                if job.uncertain {
                    if let remoteID = try await client.find(job.payload) {
                        try await acknowledge(index: index, remoteID: remoteID)
                        deliveredCount += 1
                        continue
                    }
                    throw TogglError.uncertain // No blind retry after an ambiguous POST.
                }
                let currentStatus = try await TogglExportDataActor.status(sessionID: job.sessionID, container: container)
                guard currentStatus != nil else {
                    var cancelled = state
                    cancelled.jobs[index].isCancelled = true
                    try await persist(cancelled)
                    continue
                }
                guard currentStatus == FlowSessionStatus.completed.rawValue else { continue }
                var dispatching = state
                dispatching.jobs[index].uncertain = true
                try await persist(dispatching)
                do {
                    let remoteID = try await client.create(job.payload)
                    try await acknowledge(index: index, remoteID: remoteID)
                    deliveredCount += 1
                } catch {
                    if Self.definitelyNotCreated(error) {
                        var retryable = state
                        retryable.jobs[index].uncertain = false
                        try await persist(retryable)
                    }
                    throw error
                }
            }
            if deliveredCount > 0 {
                var finished = state
                finished.configuration?.lastSyncedAt = now
                try await persist(finished)
                lastSyncResult = .delivered(deliveredCount)
            } else {
                lastSyncResult = pendingJobs(for: deviceID).isEmpty ? .noNewEntries : .waitingForCompletion
            }
            syncErrorMessage = nil
        } catch {
            present(error)
            if !(error is CancellationError) { syncErrorMessage = error.localizedDescription }
        }
    }

    private func acknowledge(index: Int, remoteID: Int64) async throws {
        guard remoteID > 0 else { throw ConnectorProviderError.invalidResponse }
        var updated = state
        updated.jobs[index].remoteID = remoteID
        updated.jobs[index].uncertain = false
        try await persist(updated)
    }

    private func prepareRecordingIdentity() throws {
        guard deviceID == nil else { return }
        guard authorizeDeviceID() != nil else { throw TogglError.recordingIdentity }
    }

    private func client() throws -> any TogglTrackClientProtocol {
        if let sessionToken { return factory(sessionToken) }
        return try ConnectorKeychainInteraction.$allowed.withValue(false) {
            guard let token = try credentials.read(for: .toggl)?.accessToken else { throw TogglError.credentials }
            return factory(token)
        }
    }

    private func checkAccount(_ client: any TogglTrackClientProtocol) async throws {
        guard try await client.account().id == configuration?.account.id else { throw TogglError.credentials }
    }

    private func ensureLoaded() async throws {
        guard !storageFailed else { throw TogglError.storage }
        guard !isLoaded else { return }
        guard let fileStorage else { isLoaded = true; return }
        let task: Task<TogglExportState, Error>
        if let loadTask { task = loadTask }
        else {
            task = Task { try await fileStorage.load() }
            loadTask = task
        }
        do {
            let loaded = try await task.value
            guard !isLoaded else { return }
            state = loaded
            isLoaded = true
            loadTask = nil
        } catch {
            storageFailed = true
            loadTask = nil
            throw TogglError.storage
        }
    }

    private func persist(_ value: TogglExportState) async throws {
        guard value.version != state.version || value.configuration != state.configuration || value.jobs != state.jobs else { return }
        do {
            if let fileStorage { try await fileStorage.save(value) }
            else { try storage?.save(value) }
            state = value
        } catch { throw TogglError.storage }
    }

    private func finish() {
        isBusy = false
        let waiters = idleWaiters
        idleWaiters.removeAll()
        waiters.forEach { $0.resume() }
    }

    private func begin() -> Bool {
        guard !isBusy, !storageFailed else { return false }
        errorMessage = nil
        lastSyncResult = nil
        isBusy = true
        return true
    }

    private func present(_ error: any Error) {
        if case TogglError.rateLimited(let seconds) = error {
            retryNotBefore = max(retryNotBefore, .now.addingTimeInterval(max(0, seconds)))
        }
        if error is CancellationError { return }
        errorMessage = error.localizedDescription
    }

    private static func definitelyNotCreated(_ error: any Error) -> Bool {
        if let error = error as? TogglError {
            switch error {
            case .credentials, .rejected, .rateLimited: return true
            default: return false
            }
        }
        if let error = error as? URLError {
            return [.notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed].contains(error.code)
        }
        return false
    }
}
#endif

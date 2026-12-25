import Foundation

nonisolated enum ConnectorStoreError: LocalizedError {
    case keychain, configuration, missingConnection, chooseSources, missingArea, busy
    var errorDescription: String? {
        switch self {
        case .keychain: String(localized: "アクセスキーを保存または読み込めませんでした。端末のロックを解除して再試行してください。")
        case .configuration: String(localized: "接続設定を読み込めませんでした。接続を設定し直してください。")
        case .missingConnection: String(localized: "サービスに接続してください。")
        case .chooseSources: String(localized: "読み込むリストを選択してください。")
        case .missingArea: String(localized: "読み込み先の分野を選択してください。")
        case .busy: String(localized: "接続処理が終わるまでお待ちください。")
        }
    }
}

nonisolated struct ConnectorConnection: Codable, Equatable, Identifiable {
    var provider: ConnectorProviderID
    var account: ConnectorAccount
    var selectedSourceIDs: Set<String> = []
    var areaID: UUID?
    /// Optional for decoding configurations saved before per-source routing.
    var sourceAreaIDs: [String: UUID]?
    var resolvedSourceAreaIDs: [String: UUID] {
        if let sourceAreaIDs { return sourceAreaIDs }
        guard let areaID else { return [:] }
        return Dictionary(uniqueKeysWithValues: selectedSourceIDs.map { ($0, areaID) })
    }
    /// Older connections have no switch setting and remain active.
    var isPaused: Bool?
    var isEnabled: Bool { isPaused != true }
    var lastSyncedAt: Date?
    var lastImportedCount: Int = 0
    var id: ConnectorProviderID { provider }
}

#if os(macOS) || os(iOS)
import Combine
import SwiftData

@MainActor
protocol ConnectorAuthorizing {
    func authorize(using browser: any ConnectorWebAuthenticating) async throws -> ConnectorCredentials
    func refresh(_ credentials: ConnectorCredentials) async throws -> ConnectorCredentials
}

extension TodoistAuthorization: ConnectorAuthorizing {}

@MainActor
final class ConnectorStore: ObservableObject {
    @Published private(set) var connections: [ConnectorConnection] = []
    @Published private(set) var sources: [ConnectorProviderID: [ConnectorSource]] = [:]
    @Published private(set) var busyProvider: ConnectorProviderID?
    @Published var errorMessage: String?

    private let defaults: UserDefaults
    private let credentials: any ConnectorCredentialStorage
    private let authorization: any ConnectorAuthorizing
    private let browser: any ConnectorWebAuthenticating
    private let clientFactory: ((ConnectorProviderID, String?) -> any ConnectorClient)?
    private var actionObserver: NSObjectProtocol?
    private var pendingRequests: [SyncRequest] = []
    private var syncWorker: Task<Void, Never>?
    private var providerIdleWaiters: [CheckedContinuation<Void, Never>] = []

    private struct SyncRequest {
        let providers: Set<ConnectorProviderID>
        let context: ModelContext
        let completion: CheckedContinuation<Void, Never>?
    }
    private static let settingsKey = "connectors.connections.v1"

    init(
        defaults: UserDefaults? = nil,
        credentials: (any ConnectorCredentialStorage)? = nil,
        browser: (any ConnectorWebAuthenticating)? = nil,
        authorization: (any ConnectorAuthorizing)? = nil,
        clientFactory: ((ConnectorProviderID, String?) -> any ConnectorClient)? = nil
    ) {
        let process = ProcessInfo.processInfo
        let isolated = ScreenshotMode.isEnabled() || process.arguments.contains("--uitesting") ||
            process.arguments.contains("--onboarding-preview") ||
            process.environment["XCTestConfigurationFilePath"] != nil ||
            process.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
        self.defaults = defaults ?? (isolated ? UserDefaults(suiteName: "connectors.preview.\(UUID())")! : .standard)
#if THRUFLOW_LOCAL_BETA
        self.credentials = credentials ?? InMemoryConnectorCredentials()
#else
        self.credentials = credentials ?? (isolated ? InMemoryConnectorCredentials() : ConnectorKeychain())
#endif
        self.authorization = authorization ?? TodoistAuthorization()
        self.browser = browser ?? ConnectorWebAuthenticationFactory.make()
        self.clientFactory = clientFactory
        if let data = self.defaults.data(forKey: Self.settingsKey) {
            do {
                let decoded = try JSONDecoder().decode([ConnectorConnection].self, from: data)
                guard Set(decoded.map(\.provider)).count == decoded.count else { throw ConnectorStoreError.configuration }
                connections = decoded
            } catch { errorMessage = ConnectorStoreError.configuration.localizedDescription }
        }
    }

    func connection(for provider: ConnectorProviderID) -> ConnectorConnection? {
        connections.first { $0.provider == provider }
    }

    func connectReminders() async {
        await connect(provider: .reminders, newCredentials: nil)
    }

    // Also useful for local integration tests. Production UI uses OAuth.
    func connectTodoist(apiToken: String) async {
        let token = apiToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { errorMessage = ConnectorProviderError.invalidCredential.localizedDescription; return }
        await connect(provider: .todoist, newCredentials: ConnectorCredentials(accessToken: token, completionWriteAccess: true))
    }

    func authorizeTodoist() async {
        guard begin(.todoist) else { return }
        defer { finishProviderOperation() }
        do {
            let token = try await authorization.authorize(using: browser)
            try Task.checkCancellation()
            try await finishConnection(provider: .todoist, newCredentials: token)
        } catch is CancellationError { }
        catch { present(error) }
    }

    func loadSources(for provider: ConnectorProviderID) async {
        guard begin(provider) else { return }
        defer { finishProviderOperation() }
        do {
            let client = try await client(for: provider)
            let available = try await client.sources()
            try Task.checkCancellation()
            sources[provider] = available
        } catch is CancellationError { }
        catch { present(error) }
    }

    func configure(provider: ConnectorProviderID, sourceIDs: Set<String>, areaID: UUID) throws {
        guard busyProvider == nil else { throw ConnectorStoreError.busy }
        guard var connection = connection(for: provider) else { throw ConnectorStoreError.missingConnection }
        guard !sourceIDs.isEmpty else { throw ConnectorStoreError.chooseSources }
        guard let available = sources[provider], sourceIDs.isSubset(of: Set(available.map(\.id))) else {
            throw ConnectorProviderError.sourceUnavailable
        }
        connection.selectedSourceIDs = sourceIDs
        connection.areaID = areaID
        connection.sourceAreaIDs = Dictionary(uniqueKeysWithValues: sourceIDs.map { ($0, areaID) })
        try replace(connection)
    }

    func configure(provider: ConnectorProviderID, sourceAreaIDs: [String: UUID]) throws {
        guard busyProvider == nil else { throw ConnectorStoreError.busy }
        guard var connection = connection(for: provider) else { throw ConnectorStoreError.missingConnection }
        let sourceIDs = Set(sourceAreaIDs.keys)
        guard sourceIDs.isEmpty || sources[provider].map({ sourceIDs.isSubset(of: Set($0.map(\.id))) }) == true else {
            throw ConnectorProviderError.sourceUnavailable
        }
        connection.sourceAreaIDs = sourceAreaIDs
        connection.selectedSourceIDs = sourceIDs
        connection.areaID = nil
        try replace(connection)
    }

    func setEnabled(_ enabled: Bool, for provider: ConnectorProviderID) throws {
        guard busyProvider == nil else { throw ConnectorStoreError.busy }
        guard var connection = connection(for: provider) else { throw ConnectorStoreError.missingConnection }
        guard enabled != connection.isEnabled else { return }
        connection.isPaused = !enabled
        try replace(connection)
        errorMessage = nil
    }

    func disconnect(provider: ConnectorProviderID) throws {
        guard busyProvider == nil else { throw ConnectorStoreError.busy }
        try credentials.remove(for: provider)
        try persist(connections.filter { $0.provider != provider })
        sources.removeValue(forKey: provider)
        errorMessage = nil
    }

    func synchronize(provider: ConnectorProviderID, modelContext: ModelContext) async {
        guard !Task.isCancelled else { return }
        await withCheckedContinuation { completion in
            enqueue(providers: [provider], modelContext: modelContext, completion: completion)
        }
    }

    private func synchronizeNow(provider: ConnectorProviderID, modelContext: ModelContext) async {
        guard connection(for: provider)?.isEnabled != false, begin(provider) else { return }
        defer { finishProviderOperation() }
        do {
            guard var connection = connection(for: provider) else { throw ConnectorStoreError.missingConnection }
            guard !connection.selectedSourceIDs.isEmpty else { throw ConnectorStoreError.chooseSources }
            let sourceAreaIDs = connection.resolvedSourceAreaIDs
            guard !sourceAreaIDs.isEmpty else { throw ConnectorStoreError.missingArea }
            guard !modelContext.hasChanges else { throw ConnectorStoreError.busy }
            let client = try await client(for: provider)
            guard try await client.account().id == connection.account.id else {
                throw ConnectorProviderError.invalidCredential
            }
            try Task.checkCancellation()
            let container = modelContext.container
            let accountID = connection.account.id
            let linked = try await ConnectorPersistenceActor.perform(modelContainer: container) { worker in
                try await worker.linkedTasks(provider: provider, accountID: accountID)
            }
            try await sendPendingCompletions(
                client: client, connection: connection, todos: linked,
                modelContext: modelContext
            )
            let refreshStartedAt = Date.now
            let activeTasks = try await client.tasks(sourceIDs: connection.selectedSourceIDs)
            let completedSince = connection.lastSyncedAt
                ?? linked.map { $0.link.lastSyncedAt }.min()
            let completedTasks: [ConnectorTask]
            if let completedSince {
                completedTasks = try await client.completedTasks(
                    sourceIDs: connection.selectedSourceIDs,
                    since: completedSince.addingTimeInterval(-60), until: refreshStartedAt
                )
            } else { completedTasks = [] }
            // A reopened/recurring active item wins over its older completion record.
            let tasks = activeTasks + completedTasks
            try Task.checkCancellation()
            guard !modelContext.hasChanges else { throw ConnectorStoreError.busy }
            let now = Date.now
            let preparation = try await ConnectorPersistenceActor.perform(modelContainer: container) { worker in
                try await worker.prepareImport(tasks, provider: provider, accountID: accountID)
            }
            guard !modelContext.hasChanges else { throw ConnectorStoreError.busy }
            let result = try applyPreparedImport(preparation, tasks: tasks, provider: provider,
                accountID: accountID, sourceAreaIDs: sourceAreaIDs, container: container, now: now)
            connection.lastSyncedAt = refreshStartedAt
            connection.lastImportedCount = result.inserted
            try replace(connection)
        } catch is CancellationError { }
        catch { present(error) }
    }

    /// Registration does not read the database or schedule work. Only explicit
    /// application commands publish this notification after successful commits.
    func observeUserActions(modelContainer: ModelContainer) {
        guard actionObserver == nil else { return }
        actionObserver = NotificationCenter.default.addObserver(
            forName: ConnectorUserActionCenter.notification, object: nil, queue: .main
        ) { [weak self, weak modelContainer] notification in
            MainActor.assumeIsolated {
                guard let self, let modelContainer,
                      let request = notification.object as? ConnectorUserActionCenter.Request,
                      request.modelContainer === modelContainer else { return }
                switch request.action {
                case .taskCompletion:
                    self.requestConfiguredSync(modelContext: modelContainer.mainContext)
                }
            }
        }
    }

    func requestConfiguredSync(modelContext: ModelContext) {
        let providers = Set(connections.filter {
            $0.isEnabled && !$0.resolvedSourceAreaIDs.isEmpty
        }.map(\.provider))
        guard !providers.isEmpty else { return }
        enqueue(providers: providers, modelContext: modelContext)
    }

    func synchronizeConfigured(modelContext: ModelContext) async {
        let providers = Set(connections.filter {
            $0.isEnabled && !$0.resolvedSourceAreaIDs.isEmpty
        }.map(\.provider))
        guard !providers.isEmpty else { return }
        await withCheckedContinuation { completion in
            enqueue(providers: providers, modelContext: modelContext, completion: completion)
        }
    }

    /// Await already requested actions without starting a probe or retry.
    func waitForUserRequests() async {
        while let worker = syncWorker { await worker.value }
    }

    private func enqueue(providers: Set<ConnectorProviderID>, modelContext: ModelContext,
                         completion: CheckedContinuation<Void, Never>? = nil) {
        pendingRequests.append(SyncRequest(providers: providers, context: modelContext, completion: completion))
        guard syncWorker == nil else { return }
        syncWorker = Task { [weak self] in
            await self?.drainUserRequests()
        }
    }

    private func drainUserRequests() async {
        defer { syncWorker = nil }
        while let first = pendingRequests.first {
            let batch = pendingRequests.filter { $0.context.container === first.context.container }
            pendingRequests.removeAll { $0.context.container === first.context.container }
            let providers = batch.reduce(into: Set<ConnectorProviderID>()) { $0.formUnion($1.providers) }
            await ConnectorKeychainInteraction.$allowed.withValue(false) {
                for provider in providers.sorted(by: { $0.rawValue < $1.rawValue }) {
                    while busyProvider != nil {
                        await withCheckedContinuation { providerIdleWaiters.append($0) }
                    }
                    await synchronizeNow(provider: provider, modelContext: first.context)
                }
            }
            batch.forEach { $0.completion?.resume() }
        }
    }

    private func sendPendingCompletions(
        client: any ConnectorClient, connection: ConnectorConnection,
        todos: [ConnectorLinkedTask], modelContext: ModelContext
    ) async throws {
        let container = modelContext.container
        for todo in todos where todo.isCheckbox {
            let link = todo.link
            guard connection.selectedSourceIDs.contains(link.sourceID) else { continue }
            for change in link.completionChanges ?? [] {
                try Task.checkCancellation()
                guard !modelContext.hasChanges else { throw ConnectorStoreError.busy }
                let eligible = try await ConnectorPersistenceActor.perform(modelContainer: container) { worker in
                    try await worker.hasPendingCompletion(todoID: todo.id, identity: link.identity, changeID: change.id)
                }
                guard eligible else { continue }
                if connection.provider == .todoist,
                   try credentials.read(for: .todoist)?.completionWriteAccess != true {
                    throw TodoistAuthorizationError.reconnect
                }
                try await client.setCompletion(
                    taskID: link.taskID, sourceIDs: connection.selectedSourceIDs, change: change
                )
                try Task.checkCancellation()
                guard !modelContext.hasChanges else { throw ConnectorStoreError.busy }
                // Re-read after the network await, preserving newer local commands.
                try acknowledgeCompletion(todoID: todo.id, identity: link.identity,
                    change: change, container: container, now: .now)
            }
        }
    }

    /// The final reread/merge/save is synchronous on MainActor so local checkbox
    /// commits cannot interleave with removal of an acknowledged UUID.
    private func acknowledgeCompletion(todoID: UUID, identity: ExternalTaskLink.Identity,
                                       change: ConnectorCompletionChange, container: ModelContainer, now: Date) throws {
        let context = ModelContext(container)
        guard let todo = try context.fetch(FetchDescriptor<Todo>(predicate: #Predicate { $0.id == todoID })).first,
              var link = todo.externalTaskLink, link.identity == identity else { return }
        link.completionChanges = (link.completionChanges ?? []).filter { $0.id != change.id }
        var acknowledged = link.acknowledgedCompletionIDs ?? []
        if !acknowledged.contains(change.id) { acknowledged.append(change.id) }
        link.acknowledgedCompletionIDs = acknowledged
        link.remoteCompletion = change.isCompleted
        todo.externalTaskLinkRawValue = try link.encoded()
        todo.updatedAt = now
        try context.save()
    }

    /// Background preparation performs the full metadata scan. Final application
    /// rereads only relevant identities, merging current local queues atomically.
    private func applyPreparedImport(_ preparation: ConnectorImportPreparation,
                                     tasks: [ConnectorTask], provider: ConnectorProviderID,
                                     accountID: String, sourceAreaIDs: [String: UUID],
                                     container: ModelContainer, now: Date) throws -> ConnectorImportResult {
        let context = ModelContext(container)
        let ids = preparation.existingTodoIDs
        let todos = ids.isEmpty ? [] : try context.fetch(FetchDescriptor<Todo>(predicate: #Predicate { ids.contains($0.id) }))
        let areaIDs = Array(Set(sourceAreaIDs.values))
        let areas = try context.fetch(FetchDescriptor<Area>(predicate: #Predicate { areaIDs.contains($0.id) }))
        var destinations: [String: Area] = [:]
        for (sourceID, areaID) in sourceAreaIDs {
            guard let area = areas.first(where: { $0.id == areaID && !$0.isArchived && $0.type != .habit }) else {
                throw ConnectorStoreError.missingArea
            }
            destinations[sourceID] = area
        }
        // A local Task may have been inserted while preparation was in flight.
        var first = FetchDescriptor<Todo>(sortBy: [SortDescriptor(\Todo.sortIndex)])
        first.fetchLimit = 1
        let insertionIndex = min(preparation.insertionSortIndex,
            (try context.fetch(first).first?.sortIndex ?? 0) - 1)
        return try ConnectorTaskImporter().importTasks(tasks, provider: provider, accountID: accountID,
            areasBySourceID: destinations, modelContext: context, now: now,
            existingTodos: todos, insertionSortIndex: insertionIndex)
    }

    private func connect(provider: ConnectorProviderID, newCredentials: ConnectorCredentials?) async {
        guard begin(provider) else { return }
        defer { finishProviderOperation() }
        do { try await finishConnection(provider: provider, newCredentials: newCredentials) }
        catch is CancellationError { }
        catch { present(error) }
    }

    private func finishConnection(provider: ConnectorProviderID, newCredentials: ConnectorCredentials?) async throws {
        let client = try makeClient(provider: provider, accessToken: newCredentials?.accessToken)
        let account = try await client.account()
        let available = try await client.sources()
        try Task.checkCancellation()
        if let newCredentials { try credentials.save(newCredentials, for: provider) }
        var connection = connection(for: provider).flatMap { $0.account.id == account.id ? $0 : nil }
            ?? ConnectorConnection(provider: provider, account: account)
        connection.account = account
        try replace(connection)
        sources[provider] = available
    }

    private func client(for provider: ConnectorProviderID) async throws -> any ConnectorClient {
        guard connection(for: provider) != nil else { throw ConnectorStoreError.missingConnection }
        if provider == .reminders { return try makeClient(provider: provider, accessToken: nil) }
        guard var token = try credentials.read(for: provider) else { throw TodoistAuthorizationError.reconnect }
        if token.needsRefresh(at: .now) {
            guard token.refreshToken?.isEmpty == false else { throw TodoistAuthorizationError.reconnect }
            try Task.checkCancellation()
            // Todoist consumes the refresh token on successful rotation. Reserve it
            // before dispatch so a lost response, process exit, cancellation, or
            // failed replacement save can never replay it after the grace window.
            var pending = token
            pending.refreshToken = nil
            try credentials.save(pending, for: provider)
            let previousWriteAccess = token.completionWriteAccess
            token = try await authorization.refresh(token)
            token.completionWriteAccess = previousWriteAccess
            // Persist the replacement before any provider API read.
            try credentials.save(token, for: provider)
        }
        return try makeClient(provider: provider, accessToken: token.accessToken)
    }

    private func makeClient(provider: ConnectorProviderID, accessToken: String?) throws -> any ConnectorClient {
        if let clientFactory { return clientFactory(provider, accessToken) }
        switch provider {
        case .reminders: return RemindersConnectorClient()
        case .todoist: return TodoistConnectorClient(accessToken: accessToken ?? "")
        }
    }

    private func finishProviderOperation() {
        busyProvider = nil
        let waiters = providerIdleWaiters
        providerIdleWaiters.removeAll()
        waiters.forEach { $0.resume() }
    }

    private func begin(_ provider: ConnectorProviderID) -> Bool {
#if THRUFLOW_LOCAL_BETA
        if clientFactory == nil && ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            errorMessage = String(localized: "テスト版では外部サービスとの同期を停止しています。")
            return false
        }
#endif
        guard busyProvider == nil else { return false }
        errorMessage = nil
        busyProvider = provider
        return true
    }

    private func replace(_ connection: ConnectorConnection) throws {
        var updated = connections.filter { $0.provider != connection.provider }
        updated.append(connection)
        updated.sort { $0.provider.rawValue < $1.provider.rawValue }
        try persist(updated)
    }

    private func persist(_ updated: [ConnectorConnection]) throws {
        let data = try JSONEncoder().encode(updated)
        defaults.set(data, forKey: Self.settingsKey)
        connections = updated
    }

    private func present(_ error: any Error) {
        // Provider/authorization errors are sanitized and never contain request bodies or tokens.
        if error is ConnectorProviderError || error is ConnectorStoreError || error is TodoistAuthorizationError || error is ConnectorImportError {
            errorMessage = error.localizedDescription
        } else {
            errorMessage = String(localized: "接続を更新できませんでした。通信状態と接続設定を確認してください。")
        }
    }
}
#endif

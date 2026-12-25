#if THRUFLOW_LOCAL_BETA
import Combine
import Foundation
import SwiftData

/// The selection is frozen at process launch. Switching can never redirect an
/// existing ModelContainer (in particular, an imported copy) to the server.
@MainActor
enum BetaStorage {
    static let preference = "beta200.server"
    static let usesServer: Bool = {
        let process = ProcessInfo.processInfo
        return UserDefaults.standard.bool(forKey: preference)
            && !ScreenshotMode.isEnabled() && !AppModelContainerFactory.usesDemoData
            && process.environment["XCTestConfigurationFilePath"] == nil
            && !process.arguments.contains("--uitesting")
    }()

    static var tokenURL: URL { URL.applicationSupportDirectory.appendingPathComponent("Beta200-client-token") }
    static var configured: Bool { FileManager.default.fileExists(atPath: tokenURL.path) }

    static func isolatePreferences() {
        let defaults = UserDefaults.standard
        let lastKey = "beta200.lastServer"
        if defaults.bool(forKey: lastKey) != usesServer {
            for key in ["flow.selectedDirectionID", "flow.selectedTodoID", "flow.lastIntent"] {
                defaults.removeObject(forKey: key)
            }
            #if !os(watchOS)
            FlowTimerWidgetSnapshotStore().clear()
            ProductWidgetSnapshotStore().clearWorkspace()
            #endif
            defaults.set(usesServer, forKey: lastKey)
        }
    }
}

private nonisolated final class RejectWorkspaceRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

actor BetaWorkspaceClient {
    enum Failure: Error { case conflict, invalidResponse }
    private let token: String
    private let endpoint: URL
    private var revision: String?
    private var acknowledged: Data?
    private let session = URLSession(configuration: .ephemeral)

    init(tokenURL: URL, port: UInt16 = 8272) throws {
        let token = try String(contentsOf: tokenURL, encoding: .ascii).trimmingCharacters(in: .whitespacesAndNewlines)
        guard token.count >= 32, token.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }),
              let endpoint = URL(string: "http://127.0.0.1:\(port)/v2/workspace") else { throw Failure.invalidResponse }
        self.token = token
        self.endpoint = endpoint
    }

    func load() async throws -> BetaWorkspaceDocument {
        let (data, tag) = try await exchange(nil)
        let document = try JSONDecoder().decode(BetaWorkspaceDocument.self, from: data)
        acknowledged = try canonicalData(document)
        revision = tag
        return document
    }

    private func canonicalData(_ document: BetaWorkspaceDocument) throws -> Data {
        // Row order is stable by UUID. Also fix key order so unrelated context
        // saves cannot consume revisions or cause false conflicts.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(document)
    }

    func save(_ document: BetaWorkspaceDocument) async throws {
        guard revision != nil else { throw Failure.invalidResponse }
        let body = try canonicalData(document)
        guard body != acknowledged else { return }
        let (_, tag) = try await exchange(body)
        acknowledged = body
        revision = tag
    }

    private func exchange(_ body: Data?) async throws -> (Data, String) {
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if let body {
            request.httpMethod = "PUT"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(revision, forHTTPHeaderField: "If-Match")
        }
        let (data, response) = try await session.data(for: request, delegate: RejectWorkspaceRedirects())
        guard let http = response as? HTTPURLResponse else { throw Failure.invalidResponse }
        if http.statusCode == 412 { throw Failure.conflict }
        guard http.statusCode == 200, let tag = http.value(forHTTPHeaderField: "ETag") else { throw Failure.invalidResponse }
        return (data, tag)
    }
}

@MainActor
final class BetaWorkspaceSession: ObservableObject {
    static let shared = BetaWorkspaceSession()
    @Published private(set) var ready = false
    @Published private(set) var failure: String?
    private var loading = false
    private var observer: AnyCancellable?
    private var client: BetaWorkspaceClient?
    private var projection: ModelContainer?
    private var dirty = false
    private var writing = false

    func connect(_ container: ModelContainer) async {
        guard BetaStorage.usesServer, !loading, !ready else { return }
        loading = true
        defer { loading = false }
        failure = nil
        do {
            guard !container.configurations.isEmpty,
                  container.configurations.allSatisfy(\.isStoredInMemoryOnly) else {
                throw BetaWorkspaceDocument.Failure.unsafeContext
            }
            let connection = try BetaWorkspaceClient(tokenURL: BetaStorage.tokenURL)
            let document = try await connection.load()
            try document.restore(into: container.mainContext)
            client = connection
            projection = container
            // Only the dedicated, empty-at-start in-memory projection can be
            // serialized. Never dereference a notification's sender or objects.
            observer = NotificationCenter.default.publisher(for: ModelContext.didSave)
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in self?.scheduleSave() }
            ready = true
        } catch {
            failure = String(localized: "テストサーバに接続できません。")
        }
    }

    private func scheduleSave() {
        dirty = true
        guard !writing, failure == nil else { return }
        writing = true
        Task {
            defer { writing = false }
            guard let client, let projection else { return }
            do {
                while dirty {
                    dirty = false
                    let document = try BetaWorkspaceDocument(reading: ModelContext(projection))
                    try await client.save(document)
                }
            } catch BetaWorkspaceClient.Failure.conflict {
                failure = String(localized: "データが競合しました。アプリを再起動してください。")
            } catch {
                failure = String(localized: "テストサーバに接続できません。")
            }
        }
    }

    func retry(_ container: ModelContainer) async {
        if ready {
            failure = nil
            scheduleSave()
        } else {
            await connect(container)
        }
    }
}
#endif

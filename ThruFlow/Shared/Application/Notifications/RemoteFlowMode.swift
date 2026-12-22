import CloudKit
import CryptoKit
import Foundation
import Security
#if os(macOS)
import LocalAuthentication
#endif

/// Contains only persisted timer metadata. The channel is a session-scoped capability.
nonisolated struct RemoteFlowMode: Codable, Equatable, Sendable {
    var channel: String?
    let sessionID: UUID
    let runtime: FlowActivityRuntimeStamp
    let modeRawValue: String
    let status: String
    let timerKind: String
    let timerStartedAt: Date
    let plannedEndAt: Date
    let remainingSeconds: Int
    let progress: Double

    @MainActor init?(_ content: FlowLiveActivityContent) {
        guard let runtime = content.runtime else { return nil }
        sessionID = content.sessionID
        self.runtime = runtime
        modeRawValue = content.modeRawValue
        status = content.status.rawValue
        timerKind = content.timerKind.rawValue
        timerStartedAt = content.timerStartedAt
        plannedEndAt = content.plannedEndAt
        remainingSeconds = content.remainingSeconds
        progress = content.progress
    }
}

nonisolated enum FlowModeChannel {
    enum Failure: Error { case unavailable }

    @MainActor static func resolve(sessionID: UUID) async throws -> String {
        try await derive(sessionID: sessionID, key: sharedKey())
    }

    @MainActor static func resolveBatch(_ sessions: [UUID], _ tasks: [UUID]) async throws -> NotificationChannels {
        let key = try await sharedKey()
        return NotificationChannels(
            flows: Dictionary(uniqueKeysWithValues: sessions.map { ($0, derive(sessionID: $0, key: key)) }),
            tasks: Dictionary(uniqueKeysWithValues: tasks.map { ($0, digest("thruflow.task-reminder.v1/" + $0.uuidString, key: key)) })
        )
    }

    @MainActor private static func sharedKey() async throws -> Data {
        guard AppModelContainerFactory.usesCloudKitForCurrentProcess else { throw Failure.unavailable }
        let container = CKContainer(identifier: AppModelContainerFactory.cloudKitContainerIdentifier)
        let account = try await container.userRecordID().recordName
        let key = try await Task.detached(priority: .utility) {
            try accountKey(for: account)
        }.value
        return key
    }

    static func derive(sessionID: UUID, key: Data) -> String {
        digest("thruflow.flow-mode.v1/" + sessionID.uuidString, key: key)
    }

    private static func digest(_ scope: String, key: Data) -> String {
        let mac = HMAC<SHA256>.authenticationCode(for: Data(scope.utf8), using: SymmetricKey(data: key))
        return mac.map { String(format: "%02x", $0) }.joined()
    }

    // Only the receiving iPhone provisions this key. An independently generated
    // Mac key would silently create a different channel during initial sync.
    private static func accountKey(for account: String) throws -> Data {
#if DEBUG
        let environment = "development"
#else
        let environment = "production"
#endif
        let identity: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.shigorefu.thruflow.flow-mode.v1." + environment,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: true,
            kSecUseDataProtectionKeychain as String: true
        ]
        func read() -> (OSStatus, Data?) {
            var query = identity
#if os(macOS)
            let context = LAContext()
            context.interactionNotAllowed = true
            query[kSecUseAuthenticationContext as String] = context
#endif
            query[kSecReturnData as String] = true
            var value: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &value)
            return (status, value as? Data)
        }
        let (status, existing) = read()
        if status == errSecSuccess, let existing, existing.count == 32 { return existing }
#if os(iOS)
        guard status == errSecItemNotFound else { throw Failure.unavailable }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw Failure.unavailable }
        let secret = Data(bytes)
        var query = identity
        query[kSecValueData as String] = secret
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let result = SecItemAdd(query as CFDictionary, nil)
        if result == errSecSuccess { return secret }
        if result == errSecDuplicateItem {
            let (status, key) = read()
            if status == errSecSuccess, let key, key.count == 32 { return key }
        }
#endif
        throw Failure.unavailable
    }
}

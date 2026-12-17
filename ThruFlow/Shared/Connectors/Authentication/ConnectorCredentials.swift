import Foundation
import Security
import LocalAuthentication

nonisolated enum ConnectorKeychainInteraction {
    @TaskLocal static var allowed = true

    static func context(allowed: Bool) -> LAContext {
        let context = LAContext()
#if os(macOS)
        // Foreground actions may migrate legacy credentials, but never request UI.
        context.interactionNotAllowed = true
#else
        context.interactionNotAllowed = !allowed
#endif
        return context
    }
}

nonisolated struct ConnectorCredentials: Codable, Equatable, Sendable {
    var accessToken: String
    var refreshToken: String?
    var expiresAt: Date?
    var completionWriteAccess: Bool? = nil

    func needsRefresh(at date: Date) -> Bool {
        expiresAt.map { $0.timeIntervalSince(date) < 60 } ?? false
    }
}

@MainActor
protocol ConnectorCredentialStorage {
    func read(for provider: ConnectorProviderID) throws -> ConnectorCredentials?
    func save(_ credentials: ConnectorCredentials, for provider: ConnectorProviderID) throws
    func remove(for provider: ConnectorProviderID) throws
}

/// An injectable boundary keeps credential tests away from the user's Keychain.
@MainActor
protocol ConnectorKeychainAccess {
    func copyMatching(_ query: [String: Any]) -> (status: OSStatus, data: Data?)
    func update(_ query: [String: Any], attributes: [String: Any]) -> OSStatus
    func add(_ item: [String: Any]) -> OSStatus
    func delete(_ query: [String: Any]) -> OSStatus
}

@MainActor
private final class SystemConnectorKeychainAccess: ConnectorKeychainAccess {
    func copyMatching(_ query: [String: Any]) -> (status: OSStatus, data: Data?) {
        var result: CFTypeRef?
        let status = SilentKeychain.perform(query) { SecItemCopyMatching(query as CFDictionary, &result) }
        return (status, result as? Data)
    }

    func update(_ query: [String: Any], attributes: [String: Any]) -> OSStatus {
        SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
    }

    func add(_ item: [String: Any]) -> OSStatus {
        SecItemAdd(item as CFDictionary, nil)
    }

    func delete(_ query: [String: Any]) -> OSStatus {
        SilentKeychain.perform(query) { SecItemDelete(query as CFDictionary) }
    }
}

@MainActor
final class ConnectorKeychain: ConnectorCredentialStorage {
    private let service = "com.shigorefu.thruflow.connectors.v1"
    private let access: any ConnectorKeychainAccess

    init(access: (any ConnectorKeychainAccess)? = nil) {
        self.access = access ?? SystemConnectorKeychainAccess()
    }

    func read(for provider: ConnectorProviderID) throws -> ConnectorCredentials? {
        if let data = try readData(for: provider) { return try decode(data) }
#if os(macOS)
        // Only an explicit foreground action may import an existing item after the current store is absent.
        guard ConnectorKeychainInteraction.allowed,
              let data = try readData(for: provider, useDataProtection: false) else { return nil }
        let credentials = try decode(data)
        try save(data, for: provider)
        return credentials
#else
        return nil
#endif
    }

    func save(_ credentials: ConnectorCredentials, for provider: ConnectorProviderID) throws {
        try save(JSONEncoder().encode(credentials), for: provider)
    }

    func remove(for provider: ConnectorProviderID) throws {
#if os(macOS)
        guard ConnectorKeychainInteraction.allowed else { throw ConnectorStoreError.keychain }
        // Delete the fallback first. If access is denied, keep the current item
        // and report failure rather than making an old credential reappear.
        try remove(for: provider, useDataProtection: false)
#endif
        try remove(for: provider, useDataProtection: true)
    }

    private func readData(for provider: ConnectorProviderID, useDataProtection: Bool = true) throws -> Data? {
        var query = query(for: provider, useDataProtection: useDataProtection)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        let result = access.copyMatching(query)
        if result.status == errSecItemNotFound { return nil }
        guard result.status == errSecSuccess, let data = result.data else { throw ConnectorStoreError.keychain }
        return data
    }

    private func decode(_ data: Data) throws -> ConnectorCredentials {
        do { return try JSONDecoder().decode(ConnectorCredentials.self, from: data) }
        catch { throw ConnectorStoreError.keychain }
    }

    private func save(_ data: Data, for provider: ConnectorProviderID) throws {
        let attributes: [String: Any] = [kSecValueData as String: data]
        let query = query(for: provider)
        let status = access.update(query, attributes: attributes)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            guard access.add(item) == errSecSuccess else { throw ConnectorStoreError.keychain }
        } else if status != errSecSuccess {
            throw ConnectorStoreError.keychain
        }
    }

    private func remove(for provider: ConnectorProviderID, useDataProtection: Bool) throws {
        let status = access.delete(query(for: provider, useDataProtection: useDataProtection))
        guard status == errSecSuccess || status == errSecItemNotFound else { throw ConnectorStoreError.keychain }
    }

    private func query(for provider: ConnectorProviderID, useDataProtection: Bool = true) -> [String: Any] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: provider.rawValue,
            kSecAttrSynchronizable as String: false,
            kSecUseAuthenticationContext as String: ConnectorKeychainInteraction.context(allowed: ConnectorKeychainInteraction.allowed)
        ]
#if os(macOS)
        return query.merging([kSecUseDataProtectionKeychain as String: useDataProtection]) { _, value in value }
#else
        return query
#endif
    }
}

@MainActor
final class InMemoryConnectorCredentials: ConnectorCredentialStorage {
    private var values: [ConnectorProviderID: ConnectorCredentials] = [:]
    func read(for provider: ConnectorProviderID) throws -> ConnectorCredentials? { values[provider] }
    func save(_ credentials: ConnectorCredentials, for provider: ConnectorProviderID) throws {
        values[provider] = credentials
    }
    func remove(for provider: ConnectorProviderID) throws { values.removeValue(forKey: provider) }
}

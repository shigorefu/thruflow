import Foundation
import LocalAuthentication
import Security
import Testing
@testable import ThruFlow

@MainActor
struct ConnectorKeychainTests {
    private let credentials = ConnectorCredentials(accessToken: "synthetic-token", completionWriteAccess: true)

    @Test func currentStoreKeepsDeviceOnlyAttributesAndNoninteractiveContext() throws {
        let access = FakeConnectorKeychainAccess()
        let keychain = ConnectorKeychain(access: access)
        let saved = try ConnectorKeychainInteraction.$allowed.withValue(false) {
            try keychain.save(credentials, for: .todoist)
            return try keychain.read(for: .todoist)
        }
        #expect(saved == credentials)
        #expect(access.calls.map(\.operation) == [.update, .add, .read])
        for call in access.calls {
            #expect(call.query[kSecAttrService as String] as? String == "com.shigorefu.thruflow.connectors.v1")
            #expect(call.query[kSecAttrAccount as String] as? String == "todoist")
            #expect(call.query[kSecAttrSynchronizable as String] as? Bool == false)
            #expect((call.query[kSecUseAuthenticationContext as String] as? LAContext)?.interactionNotAllowed == true)
#if os(macOS)
            #expect(call.query[kSecUseDataProtectionKeychain as String] as? Bool == true)
#else
            #expect(call.query[kSecUseDataProtectionKeychain as String] == nil)
#endif
        }
        let item = try #require(access.calls.first { $0.operation == .add })
        #expect(item.query[kSecAttrAccessible as String] as? String == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
    }

    @Test func anExistingCurrentCredentialUpdatesWithoutAddingAnotherItem() throws {
        let access = FakeConnectorKeychainAccess()
        access.items[true] = try JSONEncoder().encode(credentials)
        let keychain = ConnectorKeychain(access: access)
        let replacement = ConnectorCredentials(accessToken: "replacement")
        try keychain.save(replacement, for: .todoist)
        #expect(try keychain.read(for: .todoist) == replacement)
        #expect(access.calls.map(\.operation) == [.update, .read])
    }

#if os(macOS)
    @Test func backgroundMissNeverReadsLegacyCredentials() throws {
        let access = FakeConnectorKeychainAccess()
        access.items[false] = try JSONEncoder().encode(credentials)
        let keychain = ConnectorKeychain(access: access)
        let stored = try ConnectorKeychainInteraction.$allowed.withValue(false) {
            try keychain.read(for: .todoist)
        }
        #expect(stored == nil)
        #expect(access.calls.map(\.operation) == [.read])
        #expect(access.calls.map(\.usesDataProtection) == [true])
        #expect(access.items[true] == nil)
    }

    @Test func explicitLegacyReadCopiesOriginalBytesBeforeBackgroundReads() throws {
        let access = FakeConnectorKeychainAccess()
        let data = Data(#"{"accessToken":"synthetic-token","completionWriteAccess":true,"futureMetadata":"preserved"}"#.utf8)
        access.items[false] = data
        let keychain = ConnectorKeychain(access: access)
        #expect(try keychain.read(for: .todoist) == credentials)
        #expect(access.items[true] == data)
        #expect(access.items[false] == data)
        #expect(access.calls.map(\.operation) == [.read, .read, .update, .add])
        #expect(access.calls.map(\.usesDataProtection) == [true, false, true, true])
        #expect(access.calls.allSatisfy {
            ($0.query[kSecUseAuthenticationContext as String] as? LAContext)?.interactionNotAllowed == true
        })
        access.calls.removeAll()
        let migrated = try ConnectorKeychainInteraction.$allowed.withValue(false) {
            try keychain.read(for: .todoist)
        }
        #expect(migrated == credentials)
        #expect(access.calls.map(\.operation) == [.read])
        #expect(access.calls.map(\.usesDataProtection) == [true])
    }

    @Test func primaryFailureDoesNotFallBackOrReplaceLegacyData() throws {
        let access = FakeConnectorKeychainAccess()
        let data = try JSONEncoder().encode(credentials)
        access.items[false] = data
        access.readErrors[true] = errSecInteractionNotAllowed
        let keychain = ConnectorKeychain(access: access)
        #expect(throws: ConnectorStoreError.self) { try keychain.read(for: .todoist) }
        #expect(access.calls.count == 1)
        #expect(access.items[false] == data)
        #expect(access.items[true] == nil)
    }

    @Test func deniedOrMalformedLegacyReadDoesNotCreateCurrentItem() throws {
        for malformed in [false, true] {
            let access = FakeConnectorKeychainAccess()
            if malformed {
                access.items[false] = Data("invalid-json".utf8)
            } else {
                access.readErrors[false] = errSecAuthFailed
            }
            let keychain = ConnectorKeychain(access: access)
            #expect(throws: ConnectorStoreError.self) { try keychain.read(for: .todoist) }
            #expect(access.calls.map(\.operation) == [.read, .read])
            #expect(access.items[true] == nil)
        }
    }

    @Test func failedLegacyCopyPreservesLegacyAndReportsFailure() throws {
        let access = FakeConnectorKeychainAccess()
        let data = try JSONEncoder().encode(credentials)
        access.items[false] = data
        access.addError = errSecAuthFailed
        let keychain = ConnectorKeychain(access: access)
        #expect(throws: ConnectorStoreError.self) { try keychain.read(for: .todoist) }
        #expect(access.items[false] == data)
        #expect(access.items[true] == nil)
    }

    @Test func explicitDisconnectRemovesBothStoresAndCannotResurrectLegacy() throws {
        let access = FakeConnectorKeychainAccess()
        let data = try JSONEncoder().encode(credentials)
        access.items = [true: data, false: data]
        let keychain = ConnectorKeychain(access: access)
        try keychain.remove(for: .todoist)
        #expect(access.calls.map(\.operation) == [.delete, .delete])
        #expect(access.calls.map(\.usesDataProtection) == [false, true])
        #expect(access.calls.allSatisfy {
            ($0.query[kSecUseAuthenticationContext as String] as? LAContext)?.interactionNotAllowed == true
        })
        #expect(access.items.isEmpty)
        let restarted = ConnectorKeychain(access: access)
        #expect(try restarted.read(for: .todoist) == nil)
        #expect(access.items.isEmpty)
    }

    @Test func disconnectAlsoRemovesLegacyWhenCurrentItemIsAbsent() throws {
        let access = FakeConnectorKeychainAccess()
        access.items[false] = try JSONEncoder().encode(credentials)
        try ConnectorKeychain(access: access).remove(for: .todoist)
        #expect(access.calls.map(\.usesDataProtection) == [false, true])
        #expect(access.items.isEmpty)
    }

    @Test func deniedLegacyDeleteLeavesCurrentCredentialAndReportsFailure() throws {
        let access = FakeConnectorKeychainAccess()
        let data = try JSONEncoder().encode(credentials)
        access.items = [true: data, false: data]
        access.deleteErrors[false] = errSecAuthFailed
        let keychain = ConnectorKeychain(access: access)
        #expect(throws: ConnectorStoreError.self) { try keychain.remove(for: .todoist) }
        #expect(access.calls.map(\.usesDataProtection) == [false])
        #expect(access.items == [true: data, false: data])
    }

    @Test func failedCurrentDeleteReportsFailureAfterLegacyRemoval() throws {
        let access = FakeConnectorKeychainAccess()
        let data = try JSONEncoder().encode(credentials)
        access.items = [true: data, false: data]
        access.deleteErrors[true] = errSecAuthFailed
        #expect(throws: ConnectorStoreError.self) { try ConnectorKeychain(access: access).remove(for: .todoist) }
        #expect(access.items[false] == nil)
        #expect(access.items[true] == data)
    }

    @Test func backgroundDisconnectCannotTouchEitherStore() throws {
        let access = FakeConnectorKeychainAccess()
        let data = try JSONEncoder().encode(credentials)
        access.items = [true: data, false: data]
        let keychain = ConnectorKeychain(access: access)
        ConnectorKeychainInteraction.$allowed.withValue(false) {
            #expect(throws: ConnectorStoreError.self) { try keychain.remove(for: .todoist) }
        }
        #expect(access.calls.isEmpty)
        #expect(access.items == [true: data, false: data])
    }
#endif
}

@MainActor
private final class FakeConnectorKeychainAccess: ConnectorKeychainAccess {
    enum Operation: Equatable { case read, update, add, delete }
    struct Call {
        let operation: Operation
        let query: [String: Any]
        var usesDataProtection: Bool { query[kSecUseDataProtectionKeychain as String] as? Bool ?? true }
    }
    var items: [Bool: Data] = [:]
    var calls: [Call] = []
    var readErrors: [Bool: OSStatus] = [:]
    var deleteErrors: [Bool: OSStatus] = [:]
    var addError: OSStatus?

    func copyMatching(_ query: [String: Any]) -> (status: OSStatus, data: Data?) {
        let call = record(.read, query)
        if let error = readErrors[call.usesDataProtection] { return (error, nil) }
        guard let data = items[call.usesDataProtection] else { return (errSecItemNotFound, nil) }
        return (errSecSuccess, data)
    }

    func update(_ query: [String: Any], attributes: [String: Any]) -> OSStatus {
        let call = record(.update, query)
        guard items[call.usesDataProtection] != nil else { return errSecItemNotFound }
        items[call.usesDataProtection] = attributes[kSecValueData as String] as? Data
        return errSecSuccess
    }

    func add(_ item: [String: Any]) -> OSStatus {
        let call = record(.add, item)
        if let addError { return addError }
        guard items[call.usesDataProtection] == nil else { return errSecDuplicateItem }
        items[call.usesDataProtection] = item[kSecValueData as String] as? Data
        return errSecSuccess
    }

    func delete(_ query: [String: Any]) -> OSStatus {
        let call = record(.delete, query)
        if let error = deleteErrors[call.usesDataProtection] { return error }
        return items.removeValue(forKey: call.usesDataProtection) == nil ? errSecItemNotFound : errSecSuccess
    }

    private func record(_ operation: Operation, _ query: [String: Any]) -> Call {
        let call = Call(operation: operation, query: query)
        calls.append(call)
        return call
    }
}

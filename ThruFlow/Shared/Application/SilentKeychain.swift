import Foundation
import Security

@MainActor
enum SilentKeychain {
    // The legacy login keychain has a process-wide UI switch. Serialize these
    // synchronous calls on the main actor and restore the original policy.
    static func perform(_ query: [String: Any], operation: () -> OSStatus) -> OSStatus {
#if os(macOS)
        if query[kSecUseDataProtectionKeychain as String] as? Bool == true {
            return operation()
        }
        var previous: DarwinBoolean = false
        let status = SecKeychainGetUserInteractionAllowed(&previous)
        guard status == errSecSuccess else { return status }
        guard previous.boolValue else { return operation() }
        let disabled = SecKeychainSetUserInteractionAllowed(false)
        guard disabled == errSecSuccess else { return disabled }
        defer { SecKeychainSetUserInteractionAllowed(true) }
#endif
        return operation()
    }
}

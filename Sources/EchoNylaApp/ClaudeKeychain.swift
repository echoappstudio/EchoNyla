import EchoNylaCore
import Foundation
import Security

/// The Claude API key, kept only in the Keychain on this Mac (never synced, never in settings or
/// logs). Errors say what went wrong without the key.
enum ClaudeKeychain {
    struct Failure: Error {
        let message: String
    }

    static var service: String { "\(Bundle.main.bundleIdentifier ?? "com.echoapps.echonyla").claude-api-key" }
    static let account = "default"

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account,
         kSecAttrSynchronizable as String: kCFBooleanFalse as Any]
    }

    /// The saved key, or nil when there is none. Throws when one is saved but macOS wouldn't hand it
    /// over (access denied, the keychain locked), so that isn't taken for "no key".
    static func read() throws -> ClaudeAPIKey? {
        var search = query
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw Failure(message: "Couldn't read the saved key from the Keychain. \(reason(status)) Click Refresh Models to try again.")
        }
        guard let data = result as? Data else { return nil }
        return ClaudeAPIKey(String(decoding: data, as: UTF8.self))
    }

    static var hasKey: Bool {
        var search = query
        search[kSecReturnAttributes as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        return SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess
    }

    /// Saves the key, replacing one saved before.
    static func save(_ raw: String) throws {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw Failure(message: "Paste a key first.") }
        let data = Data(trimmed.utf8)
        let update: [String: Any] = [kSecValueData as String: data,
                                     kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            add[kSecAttrLabel as String] = "EchoNyla Claude API key"
            status = SecItemAdd(add as CFDictionary, nil)
            // The login keychain may not take the this-Mac-only setting; such an item never syncs anyway.
            if status == errSecParam {
                add[kSecAttrAccessible as String] = nil
                status = SecItemAdd(add as CFDictionary, nil)
            }
        } else if status == errSecParam {
            status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        }
        guard status == errSecSuccess else { throw Failure(message: "Couldn't save the key in the Keychain. \(reason(status))") }
    }

    /// What macOS says went wrong, in words rather than a number.
    private static func reason(_ status: OSStatus) -> String {
        let text = (SecCopyErrorMessageString(status, nil) as String?)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty else { return "(error \(status))" }
        return text.hasSuffix(".") ? text : text + "."
    }

    static func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw Failure(message: "Couldn't remove the key from the Keychain. \(reason(status))")
        }
    }
}

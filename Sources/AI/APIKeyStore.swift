import Foundation
import Security

/// Per-provider, device-only Keychain items. Never copy a key between providers
/// or silently grant network consent to a legacy saved key.
enum APIKeyStore {
    private static let service = "com.wannadevanapp.nell.ai.v1"
    private static let oldService = "com.example.healthassistant.claude"

    private static func query(_ provider: NellAIProvider) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: provider.rawValue,
         kSecAttrSynchronizable as String: false]
    }

    static func validKey(_ value: String) -> Bool {
        let bytes = value.utf8
        return !bytes.isEmpty && bytes.count <= 4096 &&
            bytes.allSatisfy { $0 >= 33 && $0 <= 126 }
    }

    @MainActor
    static func save(_ value: String, provider: NellAIProvider) throws {
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard validKey(key) else { throw AIClientError.invalidCredential }
        // Update rather than delete first, so a failed replacement retains the
        // previous credential. Revoke the current grant before replacing.
        if NellAIConnection.consent()?.provider == provider { NellAIConnection.disconnect() }
        let q = query(provider)
        let attributes: [String: Any] = [
            kSecValueData as String: Data(key.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let result = SecItemUpdate(q as CFDictionary, attributes as CFDictionary)
        if result == errSecItemNotFound {
            var item = q
            for (name, value) in attributes { item[name] = value }
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else {
                throw AIClientError.storageFailure
            }
        } else if result != errSecSuccess {
            throw AIClientError.storageFailure
        }
    }

    static func read(provider: NellAIProvider) -> String? {
        read(query(provider))
    }

    /// Compatibility for existing feature availability checks; no grant = no AI.
    static func read() -> String? {
        guard let grant = NellAIConnection.active else { return nil }
        return read(provider: grant.provider)
    }

    private static func read(_ query: [String: Any]) -> String? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let key = String(data: data, encoding: .utf8), validKey(key) else { return nil }
        return key
    }

    @MainActor
    static func clear(provider: NellAIProvider) throws {
        if NellAIConnection.consent()?.provider == provider { NellAIConnection.disconnect() }
        let result = SecItemDelete(query(provider) as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else {
            throw AIClientError.storageFailure
        }
    }

    private static var legacyQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: oldService,
         kSecAttrAccount as String: "apiKey"]
    }

    static var hasLegacyClaudeKey: Bool { read(legacyQuery) != nil }

    /// Explicit action only, never automatic on launch. Confirm the new item
    /// before removing the legacy copy. An existing newer key is not overwritten.
    @MainActor
    static func importLegacyClaudeKey() throws {
        guard read(provider: .anthropic) == nil,
              let key = read(legacyQuery) else { throw AIClientError.invalidCredential }
        try save(key, provider: .anthropic)
        try removeLegacyClaudeKey()
    }

    static func removeLegacyClaudeKey() throws {
        let result = SecItemDelete(legacyQuery as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else {
            throw AIClientError.storageFailure
        }
    }
}

import Foundation
import Security

/// The owner's own keys, one for each service. They stay in this phone's Keychain,
/// and each goes only to its own service: api.anthropic.com or openrouter.ai.
enum RouterVault {
    private static func query(_ service: RouterService) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "MobileDive") + (service == .claude ? ".anthropic" : ".openrouter"),
         kSecAttrAccount as String: "key"]
    }
    static func read(_ service: RouterService) -> String? {
        var q = query(service)
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    static func write(_ key: String, for service: RouterService) throws {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if let wrong = service.wrong(key: key) { throw GlideError.account(wrong) }
        let fields: [String: Any] = [kSecValueData as String: Data(key.utf8),
                                     kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(query(service) as CFDictionary, fields as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(query(service).merging(fields) { _, new in new } as CFDictionary, nil) }
        guard status == errSecSuccess else { throw GlideError.account("Unlock your phone to save the key.") }
    }
    static func clear(_ service: RouterService) throws {
        let status = SecItemDelete(query(service) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw GlideError.account("Couldn’t remove the saved key. Unlock your iPhone and try again.")
        }
    }
    static func saved(_ service: RouterService) -> Bool { read(service) != nil }
}

extension RouterService {
    /// Asks whether a key works. Nothing is billed for it.
    func accepts(_ key: String) async throws -> Bool {
        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: hello(key: key, timeout: 10))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 200 { return true }
        if status == 401 { return false }
        throw GlideError.account(ClaudeTrouble(status: status, body: data, service: self).message)
    }
}

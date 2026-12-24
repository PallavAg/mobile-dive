import Foundation
import Security

/// Keep the destination and its credential in a single device-only Keychain item.
struct CPA: Codable, Sendable {
    let base: URL
    let model: String
    let key: String

    static func endpoint(_ input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: text, encodingInvalidCharacters: false),
              let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              (1...65535).contains(parts.port ?? 443) else { return nil }
        let address = host.split(separator: ".", omittingEmptySubsequences: false)
        let ip = address.compactMap { UInt8($0) }
        let local = host.hasSuffix(".local") || host == "localhost" ||
            (address.count == 4 && ip.count == 4 && ip.map(String.init).joined(separator: ".") == host &&
             (ip[0] == 10 || ip[0] == 127 || ip.starts(with: [192, 168]) || (ip[0] == 172 && (16...31).contains(ip[1]))))
        guard parts.scheme?.lowercased() == "https" || (parts.scheme?.lowercased() == "http" && local) else { return nil }
        var path = parts.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        if path.hasSuffix("/chat/completions") { path.removeLast("/chat/completions".count) }
        if !path.hasSuffix("/v1") { path += "/v1" }
        parts.percentEncodedPath = path
        return parts.url
    }

    func key(for destination: URL?) -> String? {
        destination == base && !key.isEmpty ? key : nil
    }

    var setup: RouterSetup {
        RouterSetup(hands: RouterModel(id: model, name: model, maker: "CLIProxyAPI", pixels: true))
    }

    func request(_ path: String) -> URLRequest {
        var request = URLRequest(url: base.appending(path: path), timeoutInterval: 30)
        if !key.isEmpty { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        return request
    }

    func completion(_ body: [String: Any]) throws -> URLRequest {
        var request = request("chat/completions")
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var payload = body.filter { ["messages", "tools", "tool_choice"].contains($0.key) }
        payload["model"] = model
        payload["stream"] = true
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        return request
    }

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "MobileDive") + ".cliproxyapi",
         kSecAttrAccount as String: "configuration"]
    }
    static func read() -> CPA? {
        var query = query
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data,
              let config = try? JSONDecoder().decode(Self.self, from: data),
              endpoint(config.base.absoluteString) == config.base else { return nil }
        return config
    }
    func save() throws {
        let fields: [String: Any] = [kSecValueData as String: try JSONEncoder().encode(self),
                                     kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(Self.query as CFDictionary, fields as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(Self.query.merging(fields) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw CocoaError(.fileWriteNoPermission) }
    }
    static func clear() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw CocoaError(.fileWriteNoPermission) }
    }
}

/// Neither a credential nor a screenshot should follow a proxy redirect.
final class CPAEndpoint: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

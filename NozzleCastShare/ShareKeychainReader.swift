import Foundation
import Security

/// Reads Bambuddy credentials from the shared Keychain Access Group without touching UserDefaults
/// or plaintext files.
nonisolated struct ShareCredentials: Sendable {
    var baseURL: URL
    var apiKey: String
}

nonisolated enum ShareKeychainReader {
    private static let service = "com.victormanuel.NozzleCast"
    private static let accessGroupSuffix = "com.victormanuel.NozzleCast.shared"
    private static let serverKey = "bambuddy.serverURL"
    private static let apiKeyKey = "bambuddy.apiKey"

    private static var sharedAccessGroup: String? {
        guard let prefix = Bundle.main.object(forInfoDictionaryKey: "AppIdentifierPrefix") as? String,
              !prefix.isEmpty,
              !prefix.contains("$(")
        else { return nil }
        return prefix + accessGroupSuffix
    }

    static func load() -> ShareCredentials? {
        guard let rawURL = read(key: serverKey, accessGroup: sharedAccessGroup),
              let url = normalizedURL(rawURL),
              let apiKey = read(key: apiKeyKey, accessGroup: sharedAccessGroup),
              !apiKey.isEmpty
        else { return nil }
        return ShareCredentials(baseURL: url, apiKey: apiKey)
    }

    private static func read(key: String, accessGroup: String?) -> String? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        if let accessGroup {
            query[kSecAttrAccessGroup as String] = accessGroup
        }
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecMissingEntitlement, accessGroup != nil {
            return read(key: key, accessGroup: nil)
        }
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func normalizedURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var s = trimmed.contains("://") ? trimmed : "https://" + trimmed
        while s.hasSuffix("/") { s.removeLast() }
        guard let url = URL(string: s), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return nil
        }
        return url
    }
}

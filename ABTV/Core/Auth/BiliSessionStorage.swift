import Foundation
import Security

struct BiliWebSession: Codable {
    let id: UUID
    let cookies: [String: String]
    let expiresAt: Date?
    var profile: BiliUserInfo?

    var hasCredential: Bool {
        guard let credential = cookies["SESSDATA"], !credential.isEmpty else { return false }
        return expiresAt.map { $0 > Date() } ?? true
    }

    func cookieHeader(for url: URL) -> String? {
        guard hasCredential, url.scheme == "https", url.host == "api.bilibili.com",
              url.port == nil || url.port == 443 else { return nil }
        return cookies.keys.sorted().compactMap { name in
            cookies[name].map { "\(name)=\($0)" }
        }.joined(separator: "; ")
    }
}

protocol BiliSessionStorage {
    func load() throws -> BiliWebSession?
    func save(_ session: BiliWebSession) throws
    func remove() throws
}

struct KeychainBiliSessionStorage: BiliSessionStorage {
    private let item: [String: Any]

    init(service: String = "com.abtv.appletv.web-session") {
        item = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "active-account"
        ]
    }

    func load() throws -> BiliWebSession? {
        var query = item
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw StorageError() }
        return try JSONDecoder().decode(BiliWebSession.self, from: data)
    }

    func save(_ session: BiliWebSession) throws {
        let data = try JSONEncoder().encode(session)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemUpdate(item as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            let newItem = item.merging(attributes) { _, value in value }
            guard SecItemAdd(newItem as CFDictionary, nil) == errSecSuccess else { throw StorageError() }
        } else if status != errSecSuccess {
            throw StorageError()
        }
    }

    func remove() throws {
        let status = SecItemDelete(item as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw StorageError() }
    }

    struct StorageError: LocalizedError {
        var errorDescription: String? { "无法在此 Apple TV 上更新登录状态，请重试" }
    }
}

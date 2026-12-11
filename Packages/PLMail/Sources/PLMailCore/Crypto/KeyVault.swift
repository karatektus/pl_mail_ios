import Foundation
import Security

/// Where the opened user keys live on the device: the Keychain, this device
/// only, readable after the first unlock so a push can decrypt.
public protocol KeyVault: Sendable {
    func userKeys(server: String) -> [Int: [UInt8]]
    func store(_ keys: [Int: [UInt8]], server: String)
    func forget(server: String)
}

public struct KeychainVault: KeyVault {
    private let service = "de.plmail.user-keys"

    public init() {}

    public func userKeys(server: String) -> [Int: [UInt8]] {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: server,
            kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
            let data = result as? Data,
            let decoded = try? JSONDecoder().decode([String: Data].self, from: data)
        else { return [:] }
        return Dictionary(
            uniqueKeysWithValues: decoded.compactMap { key, value in
                Int(key).map { ($0, [UInt8](value)) }
            })
    }

    public func store(_ keys: [Int: [UInt8]], server: String) {
        forget(server: server)
        let encoded = Dictionary(
            uniqueKeysWithValues: keys.map { (String($0.key), Data($0.value)) })
        guard let data = try? JSONEncoder().encode(encoded) else { return }
        let item: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: server,
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        SecItemAdd(item as CFDictionary, nil)
    }

    public func forget(server: String) {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: server,
        ]
        SecItemDelete(query as CFDictionary)
    }

    /// Every server's keys: on sign-out, whoever holds the device next must
    /// not read the previous account's encrypted mail.
    public func forgetAll() {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword, kSecAttrService: service,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

/// For tests and previews: nothing leaves memory.
public final class MemoryVault: KeyVault, @unchecked Sendable {
    private let lock = NSLock()
    private var keys: [String: [Int: [UInt8]]] = [:]

    public init() {}

    public func userKeys(server: String) -> [Int: [UInt8]] {
        lock.withLock { keys[server] ?? [:] }
    }

    public func store(_ keys: [Int: [UInt8]], server: String) {
        lock.withLock { self.keys[server] = keys }
    }

    public func forget(server: String) {
        lock.withLock { _ = keys.removeValue(forKey: server) }
    }
}

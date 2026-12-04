import CryptoKit
import Foundation
import Security

/// The phone's 32-byte link key (docs/PLAN.md G.5 Keys): made once with CryptoKit, kept in the
/// Keychain with `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, never synchronised, and
/// replaced by "Forget All Macs". It is never logged and never passes through Rust or the UI
/// (trap 31).
nonisolated struct LinkKeyStore: Sendable {
    enum Failure: Error, Equatable {
        case keychain(OSStatus)
    }

    static let service = "com.simplecapture.link"
    /// One key per account; UI tests use their own account so they never replace the real key.
    let account: String

    init(account: String = "link-key") {
        self.account = account
    }

    /// The stored key, or a new one saved first.
    func key() throws -> Data {
        if let existing = try read() { return existing }
        let key = Self.makeKey()
        try write(key)
        return key
    }

    /// Replaces the key: every paired Mac has to pair again.
    @discardableResult
    func replace() throws -> Data {
        try delete()
        let key = Self.makeKey()
        try write(key)
        return key
    }

    /// Stores `key` (a paired device's link key), replacing what was there.
    func set(_ key: Data) throws {
        try delete()
        try write(key)
    }

    func delete() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.keychain(status) }
    }

    static func makeKey() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any,
        ]
    }

    func read() throws -> Data? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &out)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw Failure.keychain(status) }
        guard let data = out as? Data, data.count == 32 else { return nil }
        return data
    }

    private func write(_ key: Data) throws {
        var item = baseQuery
        item[kSecValueData as String] = key
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw Failure.keychain(status) }
    }

    /// The item's accessibility class, for the tests that check G.5's Keychain rules.
    func accessibility() -> String? {
        var query = baseQuery
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
            let attrs = out as? [String: Any]
        else { return nil }
        return attrs[kSecAttrAccessible as String] as? String
    }
}

import Foundation
import Security

enum Keychain {
    /// `deepSeekKey` is only there to clear what the first build saved.
    enum Item: String { case tonalRefresh, nuvenToken, deepSeekKey, appleUser, recoveryKey, photoKey }

    /// The recovery key follows the user to a new iPhone through iCloud Keychain. Sign-ins stay on this phone.
    private static func query(_ item: Item) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.nuvenapp.lilac", kSecAttrAccount: item.rawValue,
         kSecAttrSynchronizable: item == .recoveryKey]
    }

    /// Background refresh needs the sign-ins while the phone is locked. Photos are only opened with the app open,
    /// so their key can't be read on a locked phone. Apart from the recovery key, nothing leaves this device, not even in an iPhone backup.
    private static func access(_ item: Item) -> CFString {
        switch item {
        case .recoveryKey: kSecAttrAccessibleAfterFirstUnlock
        case .photoKey, .deepSeekKey: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        case .tonalRefresh, .nuvenToken, .appleUser: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        }
    }

    /// True only when iOS says there is no such item, not when it couldn't look.
    static func isMissing(_ item: Item) -> Bool { SecItemCopyMatching(query(item) as CFDictionary, nil) == errSecItemNotFound }

    static func get(_ item: Item) -> String? {
        var q = query(item)
        q[kSecReturnData] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func set(_ item: Item, _ value: String?) -> Bool {
        guard let value else {
            let code = SecItemDelete(query(item) as CFDictionary)
            return code == errSecSuccess || code == errSecItemNotFound
        }
        let data = Data(value.utf8)
        let update = SecItemUpdate(query(item) as CFDictionary, [kSecValueData: data, kSecAttrAccessible: access(item)] as CFDictionary)
        if update == errSecSuccess { return true }
        var q = query(item)
        q[kSecValueData] = data
        q[kSecAttrAccessible] = access(item)
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
}

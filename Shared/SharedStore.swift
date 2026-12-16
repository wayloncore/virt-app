import Foundation
import Security
import VirtCore

/// The last `today` the page sent, and the last `fasting` message (Dec 15, 2026), shared between the app and its
/// widgets (compiled into both).
///
/// It's kept in a keychain group the two share (`6WK983RXJT.com.tyleralocke.virt.shared`, in both targets'
/// entitlements), not an App Group: App Store Connect's API can't create App Groups, and a keychain group needs no
/// registration at all (every App Store profile allows the team's own groups). The copy stays on this phone
/// (`ThisDeviceOnly`), readable after the first unlock so the widgets can draw while it's locked.
///
/// Saved-data rule: keys are only ever added. `today` holds TodayInfo's JSON (its fields only ever added too); `fasting`
/// (added Dec 15, 2026) holds FastingInfo's JSON, its own item, so the build before reads its `today` exactly as it did.
enum SharedStore {
    static let group = "6WK983RXJT.com.tyleralocke.virt.shared"
    static let service = "com.tyleralocke.virt.shared"
    static let todayKey = "today"
    /// The app's own copy, for when the shared keychain can't be used (the simulator's unsigned test builds).
    static let localKey = "virt.shared.today"
    /// The last `fasting` message, for the Fasting widget (VirtCore's FastingInfo).
    static let fastingKey = "fasting"
    static let localFastingKey = "virt.shared.fasting"

    /// What the last save did, for the test build's status line.
    private(set) static var note = "not saved"

    static func saveToday(_ t: TodayInfo) {
        guard let data = t.encoded() else { return }
        let status = write(data, key: todayKey)
        if status == errSecSuccess {
            note = "saved"
        } else {
            // no shared keychain (an unsigned simulator build): the app keeps its own copy
            UserDefaults.standard.set(data, forKey: localKey)
            note = status == errSecMissingEntitlement ? "app only (no keychain group)" : "app only (\(status))"
        }
    }

    static func loadToday() -> TodayInfo? {
        if let d = read(key: todayKey), let t = TodayInfo.decodeStored(d) { return t }
        return UserDefaults.standard.data(forKey: localKey).flatMap(TodayInfo.decodeStored)
    }

    /// Forgets the saved `today` (switching who signs in: the widgets never show the last person's day).
    static func clear() {
        SecItemDelete(base(todayKey) as CFDictionary)
        UserDefaults.standard.removeObject(forKey: localKey)
        note = "cleared"
    }

    // MARK: - Fasting (the Fasting widget's copy)

    /// What the last fasting save did, for the test build's status line.
    private(set) static var fastingNote = "not saved"

    static func saveFasting(_ f: FastingInfo) {
        guard let data = f.encoded() else { return }
        let status = write(data, key: fastingKey)
        if status == errSecSuccess {
            fastingNote = "saved"
        } else {
            // no shared keychain (an unsigned simulator build): the app keeps its own copy
            UserDefaults.standard.set(data, forKey: localFastingKey)
            fastingNote = status == errSecMissingEntitlement ? "app only (no keychain group)" : "app only (\(status))"
        }
    }

    static func loadFasting() -> FastingInfo? { readFasting().info }

    /// The kept fasting copy, and whether the keychain could be read at all: before the phone's first unlock it can't,
    /// and the widget then asks again soon instead of taking "nothing" for good (VirtCore's FastingPlan.timeline).
    static func readFasting() -> (info: FastingInfo?, readable: Bool) {
        var q = base(fastingKey)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecSuccess, let d = out as? Data { return (FastingInfo.decodeStored(d), true) }
        // no shared keychain (an unsigned simulator build): the app's own copy
        if let d = UserDefaults.standard.data(forKey: localFastingKey) { return (FastingInfo.decodeStored(d), true) }
        // nothing kept is something known; anything else (locked, no keychain) isn't
        return (nil, status == errSecItemNotFound)
    }

    /// Forgets the saved fasting copy (a sign-out, a delete, a guest: the widget never shows the last person's fast).
    static func clearFasting() {
        SecItemDelete(base(fastingKey) as CFDictionary)
        UserDefaults.standard.removeObject(forKey: localFastingKey)
        fastingNote = "cleared"
    }

    private static func base(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: key,
         kSecAttrAccessGroup as String: group]
    }

    private static func write(_ data: Data, key: String) -> OSStatus {
        let q = base(key)
        let update = SecItemUpdate(q as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update != errSecItemNotFound { return update }
        var add = q
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil)
    }

    private static func read(key: String) -> Data? {
        var q = base(key)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }
}

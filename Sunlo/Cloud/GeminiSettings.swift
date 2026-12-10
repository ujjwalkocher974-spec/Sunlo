import Foundation
import Security

/// Your free Gemini key (kept in the iPhone's secure Keychain, never in
/// the app's files) and when to use Gemini.
enum GeminiSettings {
    private static let service = "com.sunlo.gemini"
    private static let account = "apiKey"

    static var apiKey: String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let key = String(data: data, encoding: .utf8),
              !key.isEmpty else { return nil }
        return key
    }

    static func saveKey(_ key: String) {
        deleteKey()
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: Data(trimmed.utf8),
        ]
        SecItemAdd(attributes as CFDictionary, nil)
    }

    static func deleteKey() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        UserDefaults.standard.removeObject(forKey: mainModelKey)
        UserDefaults.standard.removeObject(forKey: liteModelKey)
    }

    static var hasKey: Bool { apiKey != nil }

    // Which languages go to Gemini (when a key is saved).
    static let useForHindiKey = "gemini.useForHindi"
    static let useForEnglishKey = "gemini.useForEnglish"

    static var useForHindi: Bool {
        UserDefaults.standard.object(forKey: useForHindiKey) as? Bool ?? true
    }

    static var useForEnglish: Bool {
        UserDefaults.standard.object(forKey: useForEnglishKey) as? Bool ?? false
    }

    static func shouldUse(for mode: TranscriptMode) -> Bool {
        guard hasKey else { return false }
        return mode == .english ? useForEnglish : useForHindi
    }

    // The model names found for this key (Google renames models often,
    // so Sunlo looks them up instead of hard-coding them).
    static let mainModelKey = "gemini.mainModel"
    static let liteModelKey = "gemini.liteModel"

    static var mainModel: String? { UserDefaults.standard.string(forKey: mainModelKey) }
    static var liteModel: String? { UserDefaults.standard.string(forKey: liteModelKey) }

    static func saveModels(main: String, lite: String?) {
        UserDefaults.standard.set(main, forKey: mainModelKey)
        if let lite {
            UserDefaults.standard.set(lite, forKey: liteModelKey)
        } else {
            UserDefaults.standard.removeObject(forKey: liteModelKey)
        }
    }
}

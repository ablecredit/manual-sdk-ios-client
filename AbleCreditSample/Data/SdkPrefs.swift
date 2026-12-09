import Foundation
import Security

/// One saved configuration (`user_configs_json` entry).
struct UserSdkConfiguration: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var apiKey: String
    var tenantId: String
    var baseUrl: String
    var userId: String
}

/// `SdkPrefs`: login state and saved configurations. SDK keys live in the Keychain.
enum SdkPrefs {
    private static let defaults = UserDefaults.standard
    private static let prefix = "SdkPrefs."

    static var sdkInitialized: Bool {
        get { defaults.bool(forKey: prefix + "sdk_initialized") }
        set { defaults.set(newValue, forKey: prefix + "sdk_initialized") }
    }
    static var tenantId: String {
        get { defaults.string(forKey: prefix + "tenant_id") ?? "" }
        set { defaults.set(newValue, forKey: prefix + "tenant_id") }
    }
    static var userId: String {
        get { defaults.string(forKey: prefix + "user_id") ?? "" }
        set { defaults.set(newValue, forKey: prefix + "user_id") }
    }
    static var baseUrl: String {
        get { defaults.string(forKey: prefix + "base_url") ?? "" }
        set { defaults.set(newValue, forKey: prefix + "base_url") }
    }
    static var configTags: String {
        get { defaults.string(forKey: prefix + "config_tags") ?? "default" }
        set { defaults.set(newValue, forKey: prefix + "config_tags") }
    }
    static var apiKey: String {
        get { Keychain.read("api_key").map { String(decoding: $0, as: UTF8.self) } ?? "" }
        set { Keychain.write(Data(newValue.utf8), account: "api_key") }
    }

    static func saveSuccessfulConfiguration(apiKey: String, tenantId: String, userId: String, baseUrl: String, selectionId: String) {
        sdkInitialized = true
        self.apiKey = apiKey
        self.tenantId = tenantId
        self.userId = userId
        self.baseUrl = baseUrl
        configTags = selectionId
    }

    /// Logout keeps the credentials so the form reopens pre-filled.
    static func markLoggedOut() { sdkInitialized = false }

    static func loadUserConfigurations() -> [UserSdkConfiguration] {
        guard let data = Keychain.read("user_configs_json") else { return [] }
        return (try? JSONDecoder().decode([UserSdkConfiguration].self, from: data)) ?? []
    }

    static func addUserConfiguration(name: String, apiKey: String, tenantId: String, baseUrl: String, userId: String) {
        var list = loadUserConfigurations()
        list.append(UserSdkConfiguration(id: "user:\(Int64(Date().timeIntervalSince1970 * 1000))", name: name,
                                         apiKey: apiKey, tenantId: tenantId, baseUrl: baseUrl, userId: userId))
        Keychain.write(try? JSONEncoder().encode(list), account: "user_configs_json")
    }

    /// `ConfigFileImporter`: `{"configurations": [{name, apiKey, tenantId, baseUrl, userId}]}`.
    static func parseImport(_ data: Data) -> Result<[UserSdkConfiguration], SampleError> {
        let root: Any
        do { root = try JSONSerialization.jsonObject(with: data) } catch {
            return .failure(SampleError("Invalid JSON format: \(error.localizedDescription)"))
        }
        guard let object = root as? [String: Any], let array = object["configurations"] as? [Any] else {
            return .failure(SampleError("Missing 'configurations' array in JSON"))
        }
        var result: [UserSdkConfiguration] = []
        for (index, element) in array.enumerated() {
            let entry = element as? [String: Any] ?? [:]
            func value(_ key: String) -> String { (entry[key] as? String) ?? "" }
            let apiKey = value("apiKey").isEmpty ? value("sdkKey") : value("apiKey")
            let config = UserSdkConfiguration(id: "imported:\(index)", name: (entry["name"] as? String) ?? "Imported Config",
                                              apiKey: apiKey, tenantId: value("tenantId"), baseUrl: value("baseUrl"), userId: value("userId"))
            if config.apiKey.isEmpty || config.tenantId.isEmpty || config.baseUrl.isEmpty || config.userId.isEmpty {
                return .failure(SampleError("Configuration at index \(index) is missing required fields (apiKey, tenantId, baseUrl, userId)"))
            }
            result.append(config)
        }
        if result.isEmpty { return .failure(SampleError("No valid configurations found in file")) }
        return .success(result)
    }
}

/// `WrapperSettingsPrefs`.
enum WrapperSettings {
    static var wrapperToastsEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: "WrapperSettingsPrefs.wrapper_toasts_enabled") }
        set { UserDefaults.standard.set(newValue, forKey: "WrapperSettingsPrefs.wrapper_toasts_enabled") }
    }
}

/// `custom_items_prefs` / `custom_products`.
enum CustomItems {
    private static let key = "custom_items_prefs.custom_products"

    static var customProducts: [String] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([String].self, from: data)) ?? []
    }

    static var products: [String] { ["LAP", "Unsecured"] + customProducts }

    static func addCustomProduct(_ name: String) {
        var list = customProducts
        guard !list.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else { return }
        list.append(name)
        UserDefaults.standard.set(try? JSONEncoder().encode(list), forKey: key)
    }
}

/// Minimal generic-password Keychain storage, this device only.
enum Keychain {
    private static let service = "com.ablecredit.sdk.sample"

    static func read(_ account: String) -> Data? {
        var result: AnyObject?
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
        ]
        return SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess ? result as? Data : nil
    }

    static func write(_ data: Data?, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        guard let data else { return }
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(attributes as CFDictionary, nil)
    }
}

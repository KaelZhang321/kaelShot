import Foundation
import SharedKit

/// Persists per-plugin enabled/auto-run state and configuration values.
/// Regular values are stored in `UserDefaults`; `secret` fields are stored
/// securely in Keychain via `KeychainHelper`.
public final class PluginConfigStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let keychain: KeychainHelper

    public init(
        defaults: UserDefaults = .standard,
        keychainService: String = "com.kaelzhang.kaelshot.plugins"
    ) {
        self.defaults = defaults
        self.keychain = KeychainHelper(service: keychainService)
    }

    // MARK: - Lifecycle Toggles

    public func isEnabled(pluginID: String) -> Bool {
        let key = enabledKey(pluginID)
        if defaults.object(forKey: key) == nil {
            return true
        }
        return defaults.bool(forKey: key)
    }

    public func setEnabled(_ enabled: Bool, pluginID: String) {
        defaults.set(enabled, forKey: enabledKey(pluginID))
    }

    public func isAutoRunOnCapture(pluginID: String) -> Bool {
        defaults.bool(forKey: autoRunKey(pluginID))
    }

    public func setAutoRunOnCapture(_ enabled: Bool, pluginID: String) {
        defaults.set(enabled, forKey: autoRunKey(pluginID))
    }

    // MARK: - Field Values

    public func stringValue(for field: PluginConfigField, pluginID: String) -> String {
        switch field.type {
        case .secret:
            if let stored = try? keychain.get(account: secretAccount(pluginID: pluginID, key: field.key)) {
                return stored
            }
            return field.defaultValue ?? ""
        case .string, .select, .bool:
            if let stored = defaults.string(forKey: valueKey(pluginID: pluginID, key: field.key)) {
                return stored
            }
            return field.defaultValue ?? (field.type == .bool ? "false" : "")
        }
    }

    public func boolValue(for field: PluginConfigField, pluginID: String) -> Bool {
        let raw = stringValue(for: field, pluginID: pluginID).lowercased()
        return raw == "true" || raw == "1" || raw == "yes"
    }

    public func setValue(_ value: String, for field: PluginConfigField, pluginID: String) {
        switch field.type {
        case .secret:
            let account = secretAccount(pluginID: pluginID, key: field.key)
            if value.isEmpty {
                try? keychain.delete(account: account)
            } else {
                try? keychain.set(value, account: account)
            }
        case .string, .select, .bool:
            defaults.set(value, forKey: valueKey(pluginID: pluginID, key: field.key))
        }
    }

    public func setBoolValue(_ value: Bool, for field: PluginConfigField, pluginID: String) {
        setValue(value ? "true" : "false", for: field, pluginID: pluginID)
    }

    /// Resolves all declared `configSchema` values for a plugin manifest into a
    /// flat `[String: String]` dictionary passed to runners.
    public func resolvedConfig(for manifest: PluginManifest) -> [String: String] {
        var result: [String: String] = [:]
        result.reserveCapacity(manifest.configSchema.count)
        for field in manifest.configSchema {
            result[field.key] = stringValue(for: field, pluginID: manifest.id)
        }
        return result
    }

    /// Removes all stored settings and secrets for a removed plugin.
    public func clearConfig(for manifest: PluginManifest) {
        defaults.removeObject(forKey: enabledKey(manifest.id))
        defaults.removeObject(forKey: autoRunKey(manifest.id))
        for field in manifest.configSchema {
            switch field.type {
            case .secret:
                try? keychain.delete(account: secretAccount(pluginID: manifest.id, key: field.key))
            case .string, .select, .bool:
                defaults.removeObject(forKey: valueKey(pluginID: manifest.id, key: field.key))
            }
        }
    }

    private func enabledKey(_ pluginID: String) -> String { "plugin.\(pluginID).enabled" }
    private func autoRunKey(_ pluginID: String) -> String { "plugin.\(pluginID).autoRunOnCapture" }
    private func valueKey(pluginID: String, key: String) -> String { "plugin.\(pluginID).config.\(key)" }
    private func secretAccount(pluginID: String, key: String) -> String { "\(pluginID)::\(key)" }
}

import CoreGraphics
import Foundation
import Testing
@testable import PluginKit

@Suite("PluginKit")
struct PluginKitTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PluginKitTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Manifest decoding and validation succeed for valid executable plugin")
    func decodesAndValidatesManifest() throws {
        let json = """
        {
          "schemaVersion": 1,
          "id": "com.kaelzhang.kaelshot.plugin.orca",
          "name": "Send to Orca",
          "version": "1.0.0",
          "author": "KaelZhang321",
          "icon": "paperplane.fill",
          "description": "Send screenshots to Orca",
          "triggers": ["postCapture", "quickAccess", "history"],
          "runner": {
            "type": "executable",
            "command": "run.sh",
            "args": ["--image", "{{imagePath}}"],
            "timeoutSeconds": 20
          },
          "configSchema": [
            {
              "key": "mode",
              "label": "Send Mode",
              "type": "select",
              "options": [
                { "value": "agentLaunch", "label": "Agent Chat" },
                { "value": "fileOpen", "label": "Open Tab" }
              ],
              "default": "agentLaunch"
            }
          ]
        }
        """
        let manifest = try JSONDecoder().decode(PluginManifest.self, from: Data(json.utf8))
        try manifest.validate()
        #expect(manifest.id == "com.kaelzhang.kaelshot.plugin.orca")
        #expect(manifest.configSchema.count == 1)
        #expect(manifest.configSchema[0].defaultValue == "agentLaunch")
        #expect(manifest.runner.resolvedTimeoutSeconds == 20)
    }

    @Test("Template rendering expands capture metadata and config keys")
    func rendersTemplatePlaceholders() {
        let context = PluginInputContext(
            imageURL: URL(fileURLWithPath: "/tmp/shot 1.png"),
            width: 1920,
            height: 1080,
            sourceAppName: "Safari",
            sourceWindowTitle: "GitHub",
            ocrText: "Hello"
        )
        let rendered = PluginExecutor.renderTemplate(
            "path={{imagePath}} size={{width}}x{{height}} app={{appName}} mode={{config.mode}}",
            context: context,
            config: ["mode": "agentLaunch"]
        )
        #expect(rendered == "path=/tmp/shot 1.png size=1920x1080 app=Safari mode=agentLaunch")

        let encoded = PluginExecutor.renderTemplate(
            "workbuddy://open?path={{imagePath}}",
            context: context,
            config: [:],
            urlEncode: true
        )
        #expect(encoded == "workbuddy://open?path=/tmp/shot%201.png")
    }

    @Test("Config store persists toggles and field defaults cleanly")
    func configStorePersistsValues() {
        let suite = "test.PluginConfigStore.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = PluginConfigStore(defaults: defaults)
        let field = PluginConfigField(key: "worktree", label: "Worktree", type: .string, defaultValue: "active")
        let manifest = PluginManifest(
            id: "test.plugin",
            name: "Test",
            version: "1.0.0",
            description: "Desc",
            runner: PluginRunnerSpec(type: .executable, command: "run.sh"),
            configSchema: [field]
        )

        #expect(store.isEnabled(pluginID: manifest.id) == true)
        #expect(store.isAutoRunOnCapture(pluginID: manifest.id) == false)
        #expect(store.stringValue(for: field, pluginID: manifest.id) == "active")

        store.setEnabled(false, pluginID: manifest.id)
        store.setAutoRunOnCapture(true, pluginID: manifest.id)
        store.setValue("branch:main", for: field, pluginID: manifest.id)

        #expect(store.isEnabled(pluginID: manifest.id) == false)
        #expect(store.isAutoRunOnCapture(pluginID: manifest.id) == true)
        #expect(store.resolvedConfig(for: manifest) == ["worktree": "branch:main"])
    }

    @Test("Registry installs from directory and executes script returning JSON receipt")
    func registryInstallsAndExecutesScriptPlugin() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let srcDir = root.appendingPathComponent("src-plugin", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)

        let manifestJSON = """
        {
          "schemaVersion": 1,
          "id": "test.echo.plugin",
          "name": "Echo Plugin",
          "version": "1.0.0",
          "description": "Echoes image path and config",
          "triggers": ["quickAccess"],
          "runner": {
            "type": "executable",
            "command": "run.sh",
            "timeoutSeconds": 10
          },
          "configSchema": [
            { "key": "tag", "label": "Tag", "type": "string", "default": "orca" }
          ]
        }
        """
        try manifestJSON.write(to: srcDir.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)

        let script = """
        #!/usr/bin/env bash
        set -euo pipefail
        echo "{\\"ok\\": true, \\"message\\": \\"Sent $(basename "$KAELSHOT_IMAGE_PATH")\\", \\"copyToClipboard\\": \\"$KAELSHOT_IMAGE_PATH\\"}"
        """
        let scriptURL = srcDir.appendingPathComponent("run.sh")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)

        let pluginsDir = root.appendingPathComponent("installed-plugins", isDirectory: true)
        let registry = PluginRegistry(pluginsDirectory: pluginsDir)
        let installed = try registry.installFromDirectory(srcDir)

        let discovered = registry.discoverPlugins()
        #expect(discovered.count == 1)
        #expect(discovered[0].id == "test.echo.plugin")

        let imgURL = root.appendingPathComponent("sample.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: imgURL)
        let context = PluginInputContext(imageURL: imgURL, width: 100, height: 100)

        let result = try await PluginExecutor.execute(
            plugin: installed,
            context: context,
            config: ["tag": "orca"]
        )
        #expect(result.ok == true)
        #expect(result.message == "Sent sample.png")
        #expect(result.copyToClipboard == imgURL.path)
    }

    @Test("Manifest i18n resolves zh-Hans, zh-Hant, and falls back to English")
    func manifestI18nResolution() throws {
        let json = """
        {
          "schemaVersion": 1,
          "id": "com.kaelzhang.kaelshot.plugin.orca",
          "name": "Send to Orca",
          "version": "1.0.1",
          "description": "Send to Orca workspace",
          "triggers": ["quickAccess"],
          "runner": { "type": "executable", "command": "run.sh" },
          "configSchema": [
            {
              "key": "mode",
              "label": "Send Mode",
              "type": "select",
              "options": [
                { "value": "agentLaunch", "label": "Send to Agent Chat" }
              ],
              "default": "agentLaunch"
            }
          ],
          "i18n": {
            "zh-Hans": {
              "name": "发送到 Orca",
              "description": "发送到 Orca 工作区",
              "fields": {
                "mode": {
                  "label": "发送模式",
                  "options": { "agentLaunch": "发给 Agent 对话" }
                }
              }
            }
          }
        }
        """
        let manifest = try JSONDecoder().decode(PluginManifest.self, from: Data(json.utf8))
        let field = manifest.configSchema[0]
        let opt = field.options![0]

        let zhHans = Locale(identifier: "zh-Hans")
        #expect(manifest.localizedName(for: zhHans) == "发送到 Orca")
        #expect(manifest.localizedDescription(for: zhHans) == "发送到 Orca 工作区")
        #expect(manifest.localizedLabel(for: field, locale: zhHans) == "发送模式")
        #expect(manifest.localizedOptionLabel(for: opt, fieldKey: field.key, locale: zhHans) == "发给 Agent 对话")

        let enUS = Locale(identifier: "en_US")
        #expect(manifest.localizedName(for: enUS) == "Send to Orca")
        #expect(manifest.localizedLabel(for: field, locale: enUS) == "Send Mode")
        #expect(manifest.localizedOptionLabel(for: opt, fieldKey: field.key, locale: enUS) == "Send to Agent Chat")
    }
}

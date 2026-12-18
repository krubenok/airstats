import Foundation
import Testing
@testable import AirStatKit

@Suite("Configuration as code")
struct ConfigurationFileTests {
    @Test func resolution() {
        let home = URL(fileURLWithPath: "/Users/test")
        func path(_ env: [String: String], selection: String? = nil, args: [String] = []) -> String {
            ConfigurationFile.location(arguments: ["AirStats"] + args, environment: env,
                                       selection: selection, home: home).path
        }
        for invalid in ["", "relative", "~/.myconfig"] {
            #expect(path(["XDG_CONFIG_HOME": invalid]) == "/Users/test/.config/airstats/config.toml")
        }
        #expect(path([:]) == "/Users/test/.config/airstats/config.toml")
        #expect(path(["XDG_CONFIG_HOME": "/path with spaces"]) == "/path with spaces/airstats/config.toml")
        #expect(path([:], selection: "/custom.toml") == "/custom.toml")
        let env = ["AIRSTATS_CONFIG": "/environment.toml"]
        #expect(path(env, selection: "/custom.toml") == "/environment.toml")
        #expect(path(env, args: ["--config", "/override.toml"]) == "/override.toml")
    }

    @Test func legacyDirectorySeedsTOMLWithoutReplacingForkData() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let old = base.appendingPathComponent("AirStats")
        let config = base.appendingPathComponent(".config/airstats/config.toml")
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        var previous = Settings()
        previous.general.updateInterval = 10
        let original = try JSONEncoder().encode(previous)
        try original.write(to: old.appendingPathComponent("settings.json"))
        try Data([1, 2]).write(to: old.appendingPathComponent("history.bin"))
        let dir = SettingsStore.prepareDirectory(in: base)
        let json = dir.appendingPathComponent("settings.json")
        let history = dir.appendingPathComponent("history.bin")
        let migrated = try JSONDecoder().decode(Settings.self, from: Data(contentsOf: json))
        try ConfigurationFile.seed(config, with: migrated)
        #expect(try ConfigurationFile.read(config).1 == previous)
        #expect(try Data(contentsOf: history) == Data([1, 2]))
        try Data([3]).write(to: history)
        let edited = try JSONEncoder().encode(Settings.combined)
        try edited.write(to: json)
        _ = SettingsStore.prepareDirectory(in: base)
        #expect(try Data(contentsOf: history) == Data([3]))
        #expect(try Data(contentsOf: json) == edited)
        #expect(try Data(contentsOf: old.appendingPathComponent("settings.json")) == original)
    }

    @Test func sparseReadoutsHaveStableDistinctIDs() throws {
        let inherited = Data("menuBar.usesCombinedItem = false".utf8)
        #expect(try SettingsTOML.decode(inherited) == SettingsTOML.decode(inherited))
        let explicit = UUID()
        let config = Data("""
        [[menuBar.items]]
        metric = "cpuUsage"
        [[menuBar.items]]
        metric = "cpuUsage"
        [[menuBar.items]]
        metric = "gpuUsage"
        id = "\(explicit)"
        """.utf8)
        let first = try SettingsTOML.decode(config).menuBar.items.map(\.id)
        #expect(Set(first).count == 3)
        #expect(first.last == explicit)
        #expect(try SettingsTOML.decode(config).menuBar.items.map(\.id) == first)
    }

    @Test func fullRoundTrip() throws {
        var settings = Settings.combined
        settings.desktopWidget.originX = -87.5
        settings.desktopWidget.originY = 504
        settings.notifications.rules[0].isEnabled = true
        settings.shortcuts.bindings[.togglePanel] = .init(keyCode: 37, modifierFlags: 262144, characters: "l")
        settings.shortcuts.bindings[.toggleDesktopWidget] = .init(keyCode: 3, modifierFlags: 512, characters: "f")
        settings.general.launchAtLogin = true
        settings.panel.collapsedModules.remove(.network)
        let data = try SettingsTOML.encode(settings)
        let restored = try SettingsTOML.decode(data)
        #expect(restored == settings)
        #expect(try SettingsTOML.encode(restored) == data)
    }

    @Test func sparseSettingsKeepCombinedDefaults() throws {
        let result = try SettingsTOML.decode(Data("""
        # overrides
        [general]
        launchAtLogin = true
        [desktopWidget]
        width = 300
        [shortcuts.bindings.openSettings]
        characters = ","
        modifierFlags = 1048576
        keyCode = 43
        """.utf8))
        #expect(result.general.launchAtLogin)
        #expect(result.general.updateInterval == 3)
        #expect(result.menuBar.items.map(\.metric) == [.cpuUsage, .gpuUsage, .networkThroughput])
        #expect(result.shortcuts.bindings[.openSettings]?.characters == ",")
        #expect(result.desktopWidget.width == 300)
    }

    @Test(arguments: ["", "schemaVersion = 999", "general.updateIntervall = 5", "general.updateInterval = -1",
                      "general.appearance = 'invalid'", "menuBar.items = []", "general.launchAtLogin = 1",
                      "shortcuts.bindings.invalid = {}", "charts.style = [", "unknown = {}", "general.updateInterval = nan"])
    func rejectsInvalidEdits(_ text: String) {
        #expect(throws: (any Error).self) { _ = try SettingsTOML.decode(Data(text.utf8)) }
    }

    @MainActor @Test func editsPersistWithoutQuitting() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("config.toml")
        try ConfigurationFile.seed(url, with: .combined)
        let store = SettingsStore(directory: root, saveDebounce: .milliseconds(10), configurationURL: url)
        store.update { $0.general.updateInterval = 2 }
        store.update { $0.general.updateInterval = 5 }
        let deadline = ContinuousClock.now + .seconds(3)
        while try ConfigurationFile.read(url).1.general.updateInterval != 5, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(try ConfigurationFile.read(url).1 == store.settings)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("settings.json").path))
    }

    @MainActor @Test func preservesSymlinkAndExternalChanges() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let local = root.appendingPathComponent("support")
        let target = root.appendingPathComponent("repo/air.toml")
        let link = root.appendingPathComponent("config.toml")
        let fm = FileManager.default
        try fm.createDirectory(at: local, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try ConfigurationFile.seed(target, with: .combined)
        try fm.createSymbolicLink(atPath: link.path, withDestinationPath: "repo/air.toml")
        let original = try Data(contentsOf: target)
        try ConfigurationFile.seed(link, with: Settings())
        let store = SettingsStore(directory: local, configurationURL: link)
        #expect(store.storageDirectory.path == local.path)
        #expect(store.loadDiagnostic == nil)
        store.flush()
        #expect(try Data(contentsOf: target) == original)
        store.update { $0.general.updateInterval = 5 }
        store.flush()
        #expect(try fm.destinationOfSymbolicLink(atPath: link.path) == "repo/air.toml")
        #expect(try ConfigurationFile.read(target).1.general.updateInterval == 5)
        #expect(try Data(contentsOf: local.appendingPathComponent("config.backup.toml")) == original)
        #expect(!fm.fileExists(atPath: local.appendingPathComponent("settings.json").path))

        let edit = Data("# keep this comment\ngeneral.updateInterval = 10\n".utf8)
        try edit.write(to: target, options: .atomic)
        store.update { $0.general.updateInterval = 1 }
        store.flush()
        #expect(store.loadDiagnostic != nil)
        #expect(try Data(contentsOf: target) == edit)
        try store.useConfiguration(link)
        #expect(store.settings.general.updateInterval == 10)
        store.flush()
        #expect(try Data(contentsOf: target) == edit)

        let bad = Data("menuBar.items = [".utf8)
        try bad.write(to: target, options: .atomic)
        #expect(throws: (any Error).self) { try store.useConfiguration(link) }
        #expect(store.settings.general.updateInterval == 10)
        let restarted = SettingsStore(directory: local, configurationURL: link)
        #expect(restarted.loadDiagnostic != nil)
        restarted.update { $0.general.updateInterval = 2 }
        restarted.flush()
        #expect(try Data(contentsOf: target) == bad)
    }
}

import Foundation
import Observation

/// Owns the user's configuration and its persistence.
///
/// Writes are atomic and debounced: dragging the opacity slider produces one file
/// write when the drag ends, not sixty during it. A last-known-good copy is kept
/// alongside so a truncated write can never brick the app's configuration.
@MainActor
@Observable
public final class SettingsStore {

    public private(set) var settings: Settings {
        didSet {
            guard settings != oldValue else { return }
            SettingsStore.currentTheme = settings.theme
            revision &+= 1
            if !loading { scheduleSave() }
        }
    }

    /// The colour overrides the UI layer draws with, mirrored out of the store.
    ///
    /// The palette is consulted from places that have no store to read from — chart
    /// tints supplied as default argument values, and `Design.Palette.metric` itself,
    /// which is a static function called from twenty sites. Threading a store through
    /// all of them to deliver a value that is process-wide anyway would be ceremony;
    /// mirroring it here is not.
    ///
    /// Written only from `didSet` above and from `load`, both of which are main-actor
    /// confined, and always before the `revision` bump that makes SwiftUI re-read it.
    public nonisolated(unsafe) private(set) static var currentTheme = ThemeSettings()

    /// Increments on every accepted change. Views observe this to recompute
    /// derived layout without diffing the whole settings tree.
    public private(set) var revision: UInt64 = 0

    /// Set when the on-disk file could not be read and defaults were substituted,
    /// so the UI can tell the user rather than silently resetting their setup.
    public private(set) var loadDiagnostic: String?

    public private(set) var configurationURL: URL?
    public var storageDirectory: URL { fileURL.deletingLastPathComponent() }
    @ObservationIgnored private var sourceData: Data?
    @ObservationIgnored private var savedSettings: Settings?
    @ObservationIgnored private var loading = false
    private let fileURL: URL
    private let backupURL: URL
    private var saveTask: Task<Void, Never>?
    private let saveDebounce: Duration

    public init(directory: URL? = nil, saveDebounce: Duration = .milliseconds(400),
                configurationURL: URL? = nil) {
        let dir = directory ?? SettingsStore.defaultDirectory
        self.fileURL = dir.appendingPathComponent("settings.json")
        self.backupURL = dir.appendingPathComponent("settings.backup.json")
        self.saveDebounce = saveDebounce
        let (loaded, diagnostic) = SettingsStore.load(from: fileURL, backup: backupURL)
        self.settings = directory == nil && !FileManager.default.fileExists(atPath: fileURL.path) && diagnostic == nil ? .combined : loaded
        self.loadDiagnostic = diagnostic
        self.configurationURL = configurationURL ?? (directory == nil ? ConfigurationFile.location() : nil)
        if let url = self.configurationURL {
            do {
                if url == ConfigurationFile.defaultURL() {
                    try ConfigurationFile.seed(url, with: self.settings)
                }
                let (data, value) = try ConfigurationFile.read(url)
                self.settings = value
                self.sourceData = data
                self.savedSettings = value
                self.loadDiagnostic = nil
            } catch {
                self.loadDiagnostic = "Using local settings. \(error.localizedDescription) Reload after fixing \(url.path)."
            }
        }
        // `didSet` does not fire during initialisation, so the first paint would use
        // the shipped palette and only pick up the user's colours on their next edit.
        SettingsStore.currentTheme = settings.theme
    }

    /// Note that `HOME` does not redirect `applicationSupportDirectory`, so a test
    /// instance cannot be isolated by launching it with a fake home. Pass `directory:`
    /// instead; it is the only thing that keeps a test off the user's real settings.
    public nonisolated static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return prepareDirectory(in: base)
    }

    /// Both the app and --export-config use this directory. Copy the old files
    /// once, without altering the original installation or replacing fork data.
    nonisolated static func prepareDirectory(in base: URL) -> URL {
        let manager = FileManager.default
        let dir = base.appendingPathComponent("AirStats Combined", isDirectory: true)
        let legacy = base.appendingPathComponent("AirStats", isDirectory: true)
        try? manager.createDirectory(at: dir, withIntermediateDirectories: true)
        var files = ["history.bin"]
        if !manager.fileExists(atPath: dir.appendingPathComponent("settings.json").path) {
            files += ["settings.json", "settings.backup.json"]
        }
        for name in files {
            let source = legacy.appendingPathComponent(name)
            let destination = dir.appendingPathComponent(name)
            guard !manager.fileExists(atPath: destination.path), manager.fileExists(atPath: source.path) else { continue }
            try? manager.copyItem(at: source, to: destination)
        }
        return dir
    }

    // MARK: Mutation

    /// The single mutation entry point. Everything funnels through here so that
    /// persistence, clamping, and revision bumping cannot be bypassed.
    public func update(_ mutate: (inout Settings) -> Void) {
        var copy = settings
        mutate(&copy)
        settings = SettingsStore.sanitize(copy)
    }

    public func resetToDefaults() {
        settings = .combined
        flush()
    }

    public func resetSection(_ section: SettingsSection) {
        let defaults = Settings.combined
        update { s in
            switch section {
            case .general:
                let appearance = s.general.appearance
                s.general = defaults.general
                s.general.appearance = appearance
            case .menuBar: s.menuBar = defaults.menuBar
            case .charts:
                s.charts = defaults.charts
                s.panel.showsHistoryChart = defaults.panel.showsHistoryChart
                s.panel.startsWithOverview = defaults.panel.startsWithOverview
            case .desktopWidget: s.desktopWidget = DesktopWidgetSettings()
            case .notifications: s.notifications = NotificationSettings()
            case .shortcuts: s.shortcuts = ShortcutSettings()
            case .theme:
                s.theme = defaults.theme
                s.general.appearance = defaults.general.appearance
            }
        }
    }

    public enum SettingsSection: String, Sendable, CaseIterable {
        case general, menuBar, charts, desktopWidget, notifications, shortcuts, theme

        /// What this subtree is called in the window. Here rather than in the UI layer
        /// because the reset menu lists sections, not panes — one pane now edits more
        /// than one of these.
        public var label: String {
            switch self {
            case .general: return "General"
            case .menuBar: return "Menu Bar"
            case .charts: return "Charts"
            case .desktopWidget: return "Desktop Widget"
            case .notifications: return "Notifications"
            case .shortcuts: return "Shortcuts"
            case .theme: return "Colors"
            }
        }
    }

    // MARK: Import / export

    public func exportJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(settings)
    }

    /// Replace the entire configuration from a user-supplied file. Throws only when
    /// the data is not decodable at all; individual bad keys fall back to defaults.
    public func importJSON(_ data: Data) throws {
        let decoded = try JSONDecoder().decode(Settings.self, from: data)
        settings = SettingsStore.sanitize(decoded)
        flush()
    }

    /// Switch only after validation. A broken file is never promoted to the
    /// active source or overwritten by the normal quit-time flush.
    public func useConfiguration(_ url: URL) throws {
        if url != configurationURL {
            flush()
            if url == ConfigurationFile.defaultURL() { try ConfigurationFile.seed(url, with: settings) }
        }
        let (data, value) = try ConfigurationFile.read(url)
        saveTask?.cancel()
        saveTask = nil
        loading = true
        defer { loading = false }
        configurationURL = url
        sourceData = data
        savedSettings = value
        settings = value
        loadDiagnostic = nil
    }

    private func saveConfiguration(to url: URL) {
        guard let sourceData, settings != savedSettings else { return }
        do {
            // Atomic replacement of the symlink itself would sever the mise link.
            let target = url.resolvingSymlinksInPath()
            let data = try SettingsTOML.encode(settings)
            guard try Data(contentsOf: target) == sourceData else {
                throw SettingsTOML.Invalid("The file changed outside AirStats. Reload before editing.")
            }
            try sourceData.write(to: storageDirectory.appendingPathComponent("config.backup.toml"), options: .atomic)
            try data.write(to: target, options: .atomic)
            self.sourceData = data
            savedSettings = settings
            loadDiagnostic = nil
        } catch {
            loadDiagnostic = "Could not save \(url.lastPathComponent). \(error.localizedDescription)"
        }
    }

    // MARK: Persistence

    private func scheduleSave() {
        saveTask?.cancel()
        let snapshot = settings
        let url = fileURL
        let backup = backupURL
        let delay = saveDebounce
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            if let config = self.configurationURL {
                self.saveConfiguration(to: config)
            } else {
                await SettingsStore.write(snapshot, to: url, backup: backup)
            }
        }
    }

    /// Write immediately. Called on quit so nothing is lost to the debounce window.
    public func flush() {
        saveTask?.cancel()
        saveTask = nil
        if let configurationURL {
            saveConfiguration(to: configurationURL)
            return
        }
        let snapshot = settings
        let url = fileURL
        let backup = backupURL
        // Synchronous on purpose: at termination there is no later to defer to.
        SettingsStore.writeSynchronously(snapshot, to: url, backup: backup)
    }

    private nonisolated static func write(_ settings: Settings, to url: URL, backup: URL) async {
        await Task.detached(priority: .utility) {
            writeSynchronously(settings, to: url, backup: backup)
        }.value
    }

    private nonisolated static func writeSynchronously(_ settings: Settings, to url: URL, backup: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(settings) else { return }

        // Promote the current file to backup before overwriting, but only if it
        // parses — otherwise we would be preserving the corruption.
        if let existing = try? Data(contentsOf: url),
           (try? JSONDecoder().decode(Settings.self, from: existing)) != nil {
            try? existing.write(to: backup, options: .atomic)
        }
        try? data.write(to: url, options: .atomic)
    }

    private nonisolated static func load(from url: URL, backup: URL) -> (Settings, String?) {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return (Settings(), nil)
        }
        do {
            let data = try Data(contentsOf: url)
            let decoded = try JSONDecoder().decode(Settings.self, from: data)
            return (sanitize(decoded), nil)
        } catch {
            if let backupData = try? Data(contentsOf: backup),
               let decoded = try? JSONDecoder().decode(Settings.self, from: backupData) {
                return (sanitize(decoded), "Settings file was unreadable; restored the previous version.")
            }
            // Preserve the unreadable file for the user rather than deleting it.
            let quarantine = url.deletingLastPathComponent()
                .appendingPathComponent("settings.corrupt-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: url, to: quarantine)
            return (Settings(), "Settings file was unreadable and has been reset. The old file was kept at \(quarantine.lastPathComponent).")
        }
    }

    /// Enforce invariants that decoding alone cannot: cross-field consistency and
    /// states that would leave the app unusable.
    nonisolated static func sanitize(_ input: Settings) -> Settings {
        var s = input
        if !s.remoteHosts.isEmpty {
            var seen = Set<String>()
            s.remoteHosts = []
            for raw in input.remoteHosts {
                guard let name = RemoteHost.normalize(raw), seen.insert(name).inserted else { continue }
                s.remoteHosts.append(name)
                if s.remoteHosts.count == RemoteHost.limit { break }
            }
        }
        s.menuBar.items = s.menuBar.items.map { $0.sanitized() }
        if s.menuBar.items.isEmpty { s.menuBar.items = MenuBarSettings.defaultItems }
        // A user who disables every menu bar item still needs a way to open the app.
        if s.menuBar.enabledItems.isEmpty { s.menuBar.items[0].isEnabled = true }
        if s.desktopWidget.modules.isEmpty { s.desktopWidget.modules = [.cpu, .memory, .network] }
        s.general.updateInterval = min(max(s.general.updateInterval, 0.5), 60)
        s.charts.historyDuration = min(max(s.charts.historyDuration, 30), 3600)
        s.desktopWidget.opacity = min(max(s.desktopWidget.opacity, 0.2), 1)
        s.desktopWidget.inactiveOpacity = min(max(s.desktopWidget.inactiveOpacity, 0.15), s.desktopWidget.opacity)
        s.desktopWidget.width = min(max(s.desktopWidget.width, 160), 480)
        return s
    }

    public var settingsFileURL: URL { configurationURL ?? fileURL }
}

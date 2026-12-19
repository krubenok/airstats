import SwiftUI
import AppKit
import UniformTypeIdentifiers
import AirStatKit

struct AboutPane: View {
    let settings: SettingsStore
    let engine: MetricsEngine?

    @State private var transferResult: String?
    @State private var configurationError: String?
    @State private var transferFailed = false
    @State private var isConfirmingFullReset = false

    /// Live identity when the app is running; the render harness has no engine, so
    /// it shows the same fixture machine every other rendered surface shows.
    private var systemState: MetricState<SystemInfoSnapshot> {
        engine?.system ?? .value(SnapshotFixtures.system())
    }

    private var formatter: MetricFormatter {
        MetricFormatter(settings: settings.settings.general)
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: Design.Space.xl) {
                    LogoMark(size: 52)
                        .foregroundStyle(Design.Palette.primaryText)
                    VStack(alignment: .leading, spacing: Design.Space.xxs) {
                        Text("AirStats").font(.title2.weight(.medium))
                        Text(versionText).foregroundStyle(Design.Palette.secondaryText)
                    }
                    Spacer()
                }
                .padding(.vertical, Design.Space.xs)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("AirStats, \(versionText)")
            }

            Section {
                MetricContent(systemState) { system in
                    Group {
                        LabeledContent("Computer", value: system.computerName)
                        LabeledContent("Model", value: system.modelName)
                        LabeledContent("Chip", value: system.chipName)
                        LabeledContent("Cores", value: coreText(system))
                        LabeledContent("Memory", value: formatter.memory(system.totalMemoryBytes))
                        LabeledContent("System", value: "\(system.osName) \(system.osVersion) (\(system.osBuild))")
                        LabeledContent("Uptime", value: formatter.compactUptime(system.uptime))
                    }
                }
            } header: {
                Text("This Mac")
            }

            Section {
                Text(settings.settingsFileURL.path)
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                HStack {
                    Button("Choose…") { chooseConfiguration() }
                    Button("Reload") { load(settings.settingsFileURL, remember: false) }
                    Button("Reveal") {
                        NSWorkspace.shared.activateFileViewerSelecting([settings.settingsFileURL])
                    }
                    Spacer()
                    Button("Use Default File") { load(ConfigurationFile.defaultURL(), remember: true) }
                        .disabled(settings.settingsFileURL == ConfigurationFile.defaultURL())
                }
                if let diagnostic = settings.loadDiagnostic { SettingsCaution(diagnostic) }
                if let configurationError { SettingsCaution(configurationError) }
            } header: {
                Text("TOML Configuration")
            } footer: {
                SettingsFootnote("Settings changes rewrite this file in standard format, removing comments. Reload after editing it externally.")
            }

            Section {
                HStack(spacing: Design.Space.l) {
                    Button("Export…") { export() }
                        .accessibilityHint("Writes your settings to a JSON file")
                    Button("Import…") { importSettings() }
                        .accessibilityHint("Replaces your settings from a JSON file")
                    Spacer()
                }
                if let transferResult {
                    if transferFailed {
                        SettingsCaution(transferResult)
                    } else {
                        SettingsFootnote(transferResult)
                    }
                }
            } header: {
                Text("JSON Transfer")
            }

            // One section's defaults are restored from the bar under that section's
            // own pane, where the user can see what is about to change. This is the
            // only reset that reaches settings you are not looking at, so it is the
            // only one that belongs here.
            Section {
                Button("Restore All Settings…", role: .destructive) { isConfirmingFullReset = true }
                    .confirmationDialog("Restore every setting to its defaults?",
                                        isPresented: $isConfirmingFullReset) {
                        Button("Restore All Settings", role: .destructive) {
                            settings.resetToDefaults()
                            transferResult = nil
                            configurationError = SettingsWindowController.applyLoadedSettings(settings)
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("This restores all preferences and clears remote machines, custom colours, and shortcuts. Sharing on this Mac and your configuration file location stay unchanged.")
                    }
            } header: {
                Text("Reset")
            }
        }
        .settingsFormStyle()
        .textSelection(.enabled)
    }

    /// The marketing version alone. The build number beside it is what Sparkle
    /// compares releases by and means nothing to the person reading it.
    private var versionText: String {
        guard let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String else {
            // Running the bare SwiftPM binary rather than the assembled .app.
            return "Development build"
        }
        return "Version \(short)"
    }

    private func coreText(_ system: SystemInfoSnapshot) -> String {
        var text = "\(system.logicalCores)"
        if system.performanceCores > 0 || system.efficiencyCores > 0 {
            text += " (\(system.performanceCores) performance, \(system.efficiencyCores) efficiency)"
        }
        if let gpu = system.gpuCoreCount {
            text += " · \(gpu) GPU"
        }
        return text
    }

    // MARK: Import / export

    private func chooseConfiguration() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "toml") ?? .data]
        panel.directoryURL = settings.settingsFileURL.deletingLastPathComponent()
        panel.prompt = "Use Configuration"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        load(url, remember: true)
    }

    private func load(_ url: URL, remember: Bool) {
        do {
            try settings.useConfiguration(url)
            if remember {
                let selection = url == ConfigurationFile.defaultURL() ? nil : url.path
                UserDefaults.standard.set(selection, forKey: ConfigurationFile.preference)
            }
            configurationError = SettingsWindowController.applyLoadedSettings(settings)
        } catch {
            configurationError = error.localizedDescription
        }
    }

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "AirStats Settings.json"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try settings.exportJSON().write(to: url, options: .atomic)
            transferFailed = false
            transferResult = "Exported to \(url.lastPathComponent)."
        } catch {
            transferFailed = true
            transferResult = "Could not export: \(error.localizedDescription)"
        }
    }

    private func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.prompt = "Import Settings"
        panel.message = "Importing replaces your current preferences, including remote machines and shortcuts."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try settings.importJSON(Data(contentsOf: url))
            transferFailed = false
            configurationError = SettingsWindowController.applyLoadedSettings(settings)
            transferResult = "Imported from \(url.lastPathComponent)."
        } catch {
            transferFailed = true
            transferResult = "\(url.lastPathComponent) is not a settings file AirStats can read. Your settings are unchanged."
        }
    }
}

import AppKit
import Testing
import AirStatKit
@testable import AirStatUI

@MainActor
struct SettingsUsabilityTests {
    @Test func restoresKnownPaneOnly() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for name in ["removed", SettingsTab.remote.rawValue] {
            defaults.set(name, forKey: "AirStats.lastSettingsPane")
            #expect(SettingsWindowController.restoredPane(in: defaults) == (name == "removed" ? .general : .remote))
        }
    }

    @Test func customIntervalsRemainSelectable() {
        #expect(SettingsLabels.options([60, 120], including: 90) == [60, 90, 120])
        #expect(SettingsLabels.options([60, 120], including: 60) == [60, 120])
        #expect(SettingsLabels.duration(90) == "90 seconds")
        #expect(SettingsLabels.duration(5400) == "90 minutes")
        #expect(SettingsLabels.duration(1) == "1 second")
    }

    @Test func alertAndThresholdUseTheSameUnit() {
        let unit = TemperatureUnit.fahrenheit
        #expect(unit.displayThreshold(40) == 104)
        #expect(unit.displayThreshold(110) == 230)
        #expect(unit.displayThreshold(unit.storedThreshold(201)) == 201)
        let alert = ThresholdAlert(ruleID: UUID(), metric: .cpuTemperature, value: 100, threshold: 90)
        #expect(alert.message(temperatureUnit: unit).contains("212°F"))
        #expect(alert.message(temperatureUnit: unit).contains("194°F"))
        #expect(alert.message(temperatureUnit: .celsius).contains("90°C"))
    }

    @Test func recorderChangesOwnerAndClearsFeedback() {
        _ = NSApplication.shared
        let capture = ShortcutCapture()
        defer { capture.cancel() }
        capture.begin(.togglePanel) { _ in }
        capture.rejection = "Invalid key"
        capture.begin(.openSettings) { _ in }
        #expect(capture.action == .openSettings)
        #expect(capture.rejection == nil)
        capture.cancel()
        #expect(capture.action == nil)
    }

    @Test func preventsDuplicateAndEditingShortcuts() {
        let flags = NSEvent.ModifierFlags.command
        let paste = AirStatKit.KeyboardShortcut(keyCode: 9, modifierFlags: flags.rawValue, characters: "v")
        #expect(ShortcutCapture.conflict(paste, for: .openSettings, in: [:]) != nil)
        let key = AirStatKit.KeyboardShortcut(keyCode: 35, modifierFlags: flags.rawValue, characters: "p")
        let locked = AirStatKit.KeyboardShortcut(keyCode: 35, modifierFlags: flags.union(.capsLock).rawValue, characters: "P")
        #expect(ShortcutCapture.conflict(key, for: .openSettings, in: [.togglePanel: locked]) != nil)
        #expect(ShortcutCapture.conflict(key, for: .openSettings, in: [.openSettings: locked]) == nil)
    }
}

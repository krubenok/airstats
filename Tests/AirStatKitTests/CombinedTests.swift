import Foundation
import Testing
@testable import AirStatKit
@testable import AirStatUI

@Suite("Combined dashboard")
struct CombinedTests {
    @Test func profileRoundTrip() throws {
        let profile = Settings.combined
        let restored = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(profile))
        #expect(restored.panel.startsWithOverview)
        #expect(!restored.general.launchAtLogin)
        #expect(restored.menuBar.enabledItems.map(\.metric) == [.cpuUsage, .gpuUsage, .networkThroughput])
        #expect(restored.requiredSources(panelVisible: false, desktopWidgetVisible: false)
                    == [.system, .cpu, .gpu, .network])
    }

    @Test func fanRamp() {
        // Two tachometer readings below the advertised minimum on an M3 Max.
        for rpm in [0.0, 767.09, 1341.58, 1350.0] {
            let fan = FanInfo(id: 0, name: "Left", currentRPM: rpm, minRPM: 1350, maxRPM: 5349)
            #expect(fan.currentRPM == rpm)
            #expect(fan.loadFraction == 0)
        }
    }

    @Test func compactStack() {
        let model = MenuBarRenderModel(snapshot: SnapshotFixtures.nominal,
                                       history: MetricHistory(), settings: .combined, isStale: false)
        let rate = model.items[2]
        #expect(rate.primary.glyph == nil)
        #expect(rate.secondary?.glyph == nil)
        #expect(rate.primary.valueText.hasSuffix("/s"))
        #expect(rate.secondary?.valueText.hasSuffix("/s") == true)
        #expect(rate.accessibilityLabel.contains("down"))
    }
}

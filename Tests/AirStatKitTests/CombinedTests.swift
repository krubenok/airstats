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

extension CombinedTests {
    @Test func networkDeltas() {
        let lines = ",bytes_in,bytes_out,\nFinder.35,98765432,12345678,\n,bytes_in,bytes_out,\nFinder.35,0,23,\nApp.Helper.47,64,128,\nIdle.91,0,0,\n"
        let flow = NetworkExtras.parse(lines)
        #expect(flow.map(\.name) == ["App.Helper", "Finder"])
        #expect(flow.first?.up == 128)
        #expect(flow.first?.down == 64)
    }

    @MainActor @Test func inspectorEdges() {
        let screen = CGRect(x: -1280, y: 0, width: 1280, height: 700)
        for x in [-1280, -312] {
            let parent = CGRect(x: x, y: 10, width: 312, height: 600)
            let frame = CardInspector.position(parent: parent, tile: CGRect(x: x, y: 20, width: 312, height: 20),
                screen: screen, size: CGSize(width: 316, height: 536))
            #expect(screen.contains(frame))
            #expect(!frame.intersects(parent))
        }
    }
}

extension CombinedTests {
    @MainActor @Test func repeatedHourIsTwoDistinctInstants() throws {
        let local = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let first = try #require(ISO8601DateFormatter().date(from: "2026-11-01T08:15:00Z"))
        let second = ClockInspector.instant(first, hours: 1)
        let calendar = Calendar(identifier: .gregorian)
        #expect(calendar.dateComponents(in: local, from: first).hour == 1)
        #expect(calendar.dateComponents(in: local, from: second).hour == 1)
        #expect(CombinedOverview.utc(first) != CombinedOverview.utc(second))
        #expect(ClockInspector.instant(second, hours: -1) == first)
    }

    @MainActor @Test func inspectorDimensions() throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: scratch) }
        for surface in [OffscreenRenderer.Surface.sensorsDetail, .clockDetail] {
            let card: DashboardCard = surface == .sensorsDetail ? .sensors : .clock
            for scenario in [OffscreenRenderer.Scenario.nominal, .underLoad, .degraded, .pending] {
                let request = OffscreenRenderer.Request(surface: surface, scenario: scenario, isDark: true)
                let file = try OffscreenRenderer.render(request, to: scratch)
                let png = try Data(contentsOf: file)
                let width = png[16..<20].reduce(0) { ($0 << 8) | Int($1) }
                let height = png[20..<24].reduce(0) { ($0 << 8) | Int($1) }
                #expect(width == Int(card.width * 2))
                #expect(height > 40 && height < 1400)
            }
        }
    }
}

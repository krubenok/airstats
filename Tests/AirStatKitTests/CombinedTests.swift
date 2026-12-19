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
    @Test func networkDeltas() throws {
        let header = ",bytes_in,bytes_out,\n"
        let old = try #require(NetworkExtras.counters(header + "Finder.35,510,200,\nApp.Helper.47,120,0,\nIdle.91,0,0,\n"))
        let new = try #require(NetworkExtras.counters(header + "Finder.35,510,430,\nApp.Helper.47,760,128,\nIdle.91,0,0,\n"))
        let flow = NetworkExtras.rates(from: old, to: new, elapsed: 2)
        #expect(flow.map(\.name) == ["App.Helper", "Finder"])
        #expect(flow.first?.up == 64)
        #expect(flow.first?.down == 320)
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
        for surface in OffscreenRenderer.Surface.allCases {
            guard let card = surface.card else { continue }
            for scenario in [OffscreenRenderer.Scenario.nominal, .underLoad, .degraded, .pending] {
                let request = OffscreenRenderer.Request(surface: surface, scenario: scenario, isDark: true, settings: .combined)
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

extension CombinedTests {
    @Test func networkCounterResetsAndNewPIDs() throws {
        let header = ",bytes_in,bytes_out,\n"
        let old = try #require(NetworkExtras.counters(header + "Old.2,10,12,\nReset.4,400,60,\nApp, Inc.6,300,50,\n"))
        let new = try #require(NetworkExtras.counters(header + "New.2,200,800,\nReset.4,1,80,\nApp, Inc.6,400,70,\nFirst.7,500000,600000,\n"))
        let flow = NetworkExtras.rates(from: old, to: new, elapsed: 0.2)
        #expect(flow.map(\.name) == ["App, Inc"])
        #expect(flow.first?.down == 500)
        #expect(NetworkExtras.rates(from: old, to: new, elapsed: 0).isEmpty)
        #expect(NetworkExtras.counters("unavailable") == nil)
    }

    private final class CounterSource: @unchecked Sendable {
        let lock = NSLock()
        private var reads = 0
        var count: Int { lock.withLock { reads } }
        func sample() -> NetworkExtras.Counters {
            let n = lock.withLock { reads += 1; return reads }
            return [42: .init(name: "Editor", down: UInt64(n * 200), up: 0)]
        }
    }

    @Test func immediateRehoverReusesNetworkRead() async throws {
        let source = CounterSource()
        let meter = NetworkProcessMeter { source.sample() }
        let first = try await meter.sample()
        let next = try await meter.sample()
        #expect(first.rows?.first?.name == "Editor")
        #expect(next.next == first.next)
        #expect(source.count == 2)
    }

    @Test func cancelledNetworkRead() async throws {
        let source = CounterSource()
        let meter = NetworkProcessMeter { source.sample() }
        let task = Task { try await meter.sample() }
        try await Task.sleep(for: .milliseconds(20))
        task.cancel()
        _ = try? await task.value
        #expect(source.count <= 1)
    }

    @MainActor @Test func previewNeverPublishesAnExtraGraphPoint() async throws {
        var snapshots = 0
        var previews = 0
        let core = SamplingCore(onProcessPreview: { state in
            if state.value != nil { previews += 1 }
        }) { _ in snapshots += 1 }
        core.apply(.init(baseInterval: 30, enabledSources: [.system], publicIPLookupEnabled: false))
        core.setActivity(.panel)
        core.start()
        defer { core.stop() }
        core.setEnabledSources([.system, .processes])
        core.setEnabledSources([.system])
        try await Task.sleep(for: .milliseconds(300))
        #expect(previews == 0)
        core.setEnabledSources([.system, .processes])
        for _ in 0..<100 where previews == 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(previews == 1)
        #expect(snapshots == 1)
    }
}

extension CombinedTests {
    @Test("Visible samples match the history tail before and after wrap")
    func recentSamples() {
        var ring = SampleRing(capacity: 100)
        var reference: [Float] = []
        for i in 0..<230 {
            for limit in [0, 1, 10, 80, 100, 120] {
                #expect(ring.recentValues(limit) == Array(reference.suffix(min(100, limit))))
            }
            ring.append(Float(i))
            reference.append(Float(i))
        }
    }

    @MainActor @Test("Expanded widget respects both width limits", arguments: [160, 480])
    func widgetWidths(width: Int) throws {
        var settings = Settings.combined
        settings.desktopWidget.width = Double(width)
        settings.desktopWidget.modules = PanelModule.allCases
        settings.desktopWidget.isCompact = false
        settings.desktopWidget.showsHistoryChart = true
        let request = OffscreenRenderer.Request(surface: .desktopWidget, scenario: .underLoad,
                                                scale: 1, settings: settings)
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let png = try Data(contentsOf: OffscreenRenderer.render(request, to: scratch))
        #expect(png[16..<20].reduce(0) { ($0 << 8) | Int($1) } == width)
    }
}

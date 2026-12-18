import Foundation
import Testing
@testable import AirStatKit
@testable import AirStatUI

/// Opt-in on a real Mac. Log timings and row counts only.
@MainActor
struct HoverTimingTests {
    private func cpuMS(_ who: Int32 = RUSAGE_SELF) -> Double {
        var u = rusage()
        _ = getrusage(who, &u)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) * 1000
            + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1000
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["AIRSTATS_TIME_HOVER"] == "1"))
    func measureHover() async throws {
        for _ in 0..<3 {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: dir) }
            let store = SettingsStore(directory: dir)
            store.update { $0 = .combined }
            let engine = MetricsEngine(settingsStore: store)
            engine.setOverviewVisible(true)
            engine.start()
            engine.setPanelVisible(true)
            defer { engine.stop() }
            try await Task.sleep(for: .milliseconds(500))
            let start = Date()
            let cpu = cpuMS()
            engine.setOverviewVisible(false)
            while engine.processes.value == nil && -start.timeIntervalSinceNow < 7 {
                try await Task.sleep(for: .milliseconds(10))
            }
            let rows = engine.processes.value?.processes ?? []
            print("HOVER processes ms", Int(-start.timeIntervalSinceNow * 1000), "cpu_ms", cpuMS()-cpu, "rows", rows.count)
            #expect(rows.contains { !$0.name.isEmpty })
            engine.setOverviewVisible(true)
            engine.setPanelVisible(false)
        }
        for _ in 0..<3 {
            let start = Date()
            let cpu = cpuMS(RUSAGE_CHILDREN)
            let rows = try await NetworkProcessMeter().sample().rows ?? []
            print("HOVER network ms", Int(-start.timeIntervalSinceNow * 1000), "child_ms", cpuMS(RUSAGE_CHILDREN)-cpu, "rows", rows.count)
        }
    }
}

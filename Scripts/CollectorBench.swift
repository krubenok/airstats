import AirStatKit
import Foundation

// Run from a temporary bundle so the loader finds the genuine packaged library.
// The parent measures the process between markers and sends loopback requests.
@main
struct CollectorBench {
    static func marker(_ value: String) {
        print(value)
        fflush(stdout)
    }

    @MainActor static func main() throws {
        let sharing = CommandLine.arguments.contains("--sharing")
        // Match each revision's SamplingCore configuration.
        #if SHARED
        let cpu = CPUCollector()
        #else
        let cpu = CPUCollector(includeProcessCount: false)
        #endif
        let memory = MemoryCollector()
        let disk = DiskCollector()
        let system = SystemInfoCollector()
        let full = !CommandLine.arguments.contains("--menu")
        if sharing {
            guard let server = RemoteServer.bundled else { fatalError("missing library") }
            try server.start()
            #if SHARED // Only the 2623394 baseline needs a reader switch.
            RemoteServer.connect(server, cpu: cpu, memory: memory, disk: disk, system: system)
            #endif
        }
        cpu.start()
        system.start()
        if full { memory.start(); disk.start() }
        var sink = 0.0
        var lastCPU = 0.0
        func sample(first: Bool = false, slow: Bool = false) {
            let ctx = SampleContext(elapsed: 1, isFirstSample: first, activity: full ? .panel : .menuBar)
            if let c = cpu.collect(context: ctx).value {
                lastCPU = c.total.busy
                sink += lastCPU
                precondition(c.perCore.count == c.coreKinds.count && !c.perCore.isEmpty)
            } else { precondition(first, "CPU failed") }
            if full {
                guard let m = memory.collect(context: ctx).value else { fatalError("VM read") }
                precondition(m.usedBytes == m.appBytes + m.wiredBytes + m.compressedBytes)
                sink += Double(m.usedBytes)
                if slow { _ = disk.collect(context: ctx) }
            }
            if slow { _ = system.collect(context: ctx) }
        }
        sample(first: true, slow: true)
        Thread.sleep(forTimeInterval: 0.25)
        sample(slow: true)

        marker("ready")
        while let command = readLine() {
            if command == "tick" { sample(slow: true); marker(String(lastCPU)); continue }
            else if let count = Int(command) {
                for _ in 0..<count {
                    Thread.sleep(forTimeInterval: 0.020)
                    sample()
                }
            } else { break }
            marker("done")
        }
        if sharing { RemoteServer.bundled?.stop() }
        cpu.stop()
        memory.stop()
        disk.stop()
        system.stop()
        marker(String(sink))
    }
}

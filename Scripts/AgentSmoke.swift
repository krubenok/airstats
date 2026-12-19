// Compile with Remote.swift, RemoteServer.swift and the local archive to exercise the packaged
// Rust library in the Swift process, including port ownership across restarts.
import Foundation
import LocalMetrics

@main
struct AgentSmoke {
    enum Failure: Error { case library, duplicate, response }

    @MainActor static func main() async throws {
        // Local collection must work before dlopen. A short buffer is a
        // size query and must leave both arrays completely untouched.
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var sentinel = UInt32.max
        var deltaSentinel = UInt32.max
        let cores = airstats_ticks_v1(host, &sentinel, &deltaSentinel, 1, true)
        guard cores > 0, sentinel == UInt32.max, deltaSentinel == UInt32.max,
              airstats_uptime_v1() > 0 else { throw Failure.response }

        guard let server = RemoteServer(library: URL(fileURLWithPath: CommandLine.arguments[1]))
        else { throw Failure.library }

        for cycle in 0..<3 {
            try server.start()
            defer { server.stop() }
            do {
                try server.start()
                throw Failure.duplicate
            } catch RemoteServer.Failure.portInUse {}

            // Exercise both the cold agent and the shared sampling path.
            var expectedCPU: Double?
            if cycle == 1 {
                let length = Int(cores) * Int(CPU_STATE_MAX)
                var ticks = [UInt32](repeating: 0, count: length)
                var delta = ticks
                guard airstats_ticks_v1(host, &ticks, &delta, length, true) == length / 4 else { throw Failure.response }
                try await Task.sleep(nanoseconds: 200_000_000)
                guard airstats_ticks_v1(host, &ticks, &delta, length, false) == length / 4 else { throw Failure.response }
                let total = delta.reduce(0.0) { $0 + Double($1) }
                let idle = stride(from: 2, to: length, by: 4).reduce(0.0) { $0 + Double(delta[$1]) }
                expectedCPU = (total - idle) / total
                var vm = vm_statistics64_data_t()
                var fs = statfs()
                guard airstats_vm_v1(host, &vm, ProcessInfo.processInfo.physicalMemory) != 0,
                      airstats_root_v1(&fs), airstats_uptime_v1() > 0 else { throw Failure.response }
            }

            var request = URLRequest(url: URL(string: "http://127.0.0.1:9473/v1/stats")!, timeoutInterval: 3)
            request.setValue("1", forHTTPHeaderField: "X-AirStats")
            let (data, response) = try await URLSession.shared.data(for: request)
            let reading = try RemoteReading.decode(data)
            if let expectedCPU {
                guard let cpu = reading.cpu, abs(cpu - expectedCPU) < 1e-9 else { throw Failure.response }
            }
            guard (response as? HTTPURLResponse)?.statusCode == 200, response.mimeType == "application/json",
                  reading.os == .darwin, reading.cpu != nil, reading.memory != nil,
                  reading.disk != nil, reading.uptime != nil else { throw Failure.response }
        }
        print("Three in-process start, read and stop cycles passed.")
    }
}

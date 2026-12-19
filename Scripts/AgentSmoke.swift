// Compile with Remote.swift, RemoteServer.swift and LocalMetrics.swift to exercise the packaged
// Rust library in the Swift process, including port ownership across restarts.
import Foundation

@main
struct AgentSmoke {
    enum Failure: Error { case library, duplicate, response }

    @MainActor static func main() async throws {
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
                let host = mach_host_self()
                defer { mach_port_deallocate(mach_task_self_, host) }
                let length = ProcessInfo.processInfo.processorCount * Int(CPU_STATE_MAX)
                var ticks = [UInt32](repeating: 0, count: length)
                var delta = ticks
                let core = server.metrics
                guard core.ticks(host, &ticks, &delta, length, true) == length / 4 else { throw Failure.response }
                try await Task.sleep(nanoseconds: 200_000_000)
                guard core.ticks(host, &ticks, &delta, length, false) == length / 4 else { throw Failure.response }
                let total = delta.reduce(0.0) { $0 + Double($1) }
                let idle = stride(from: 2, to: length, by: 4).reduce(0.0) { $0 + Double(delta[$1]) }
                expectedCPU = (total - idle) / total
                var vm = vm_statistics64_data_t()
                var fs = statfs()
                guard core.vm(host, &vm, ProcessInfo.processInfo.physicalMemory) != 0,
                      core.root(&fs), core.uptime() > 0 else { throw Failure.response }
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

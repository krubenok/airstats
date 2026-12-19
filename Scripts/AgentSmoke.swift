// Compile with Remote.swift and RemoteServer.swift to exercise the packaged
// Rust library in the Swift process, including port ownership across restarts.
import Foundation

@main
struct AgentSmoke {
    enum Failure: Error { case library, duplicate, response }

    @MainActor static func main() async throws {
        guard let server = RemoteServer(library: URL(fileURLWithPath: CommandLine.arguments[1]))
        else { throw Failure.library }

        for _ in 0..<3 {
            try server.start()
            defer { server.stop() }
            do {
                try server.start()
                throw Failure.duplicate
            } catch RemoteServer.Failure.portInUse {}

            var request = URLRequest(url: URL(string: "http://127.0.0.1:9473/v1/stats")!, timeoutInterval: 3)
            request.setValue("1", forHTTPHeaderField: "X-AirStats")
            let (data, response) = try await URLSession.shared.data(for: request)
            let reading = try RemoteReading.decode(data)
            guard (response as? HTTPURLResponse)?.statusCode == 200, response.mimeType == "application/json",
                  reading.os == .darwin, reading.cpu != nil, reading.memory != nil,
                  reading.disk != nil, reading.uptime != nil else { throw Failure.response }
        }
        print("Three in-process start, read and stop cycles passed.")
    }
}

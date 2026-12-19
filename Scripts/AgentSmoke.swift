// Compile together with Sources/AirStatKit/Core/Remote.swift. Uses the packaged
// helper and real URLSession to check the Go/Swift contract without a tailnet.
import Foundation

@main
struct AgentSmoke {
    enum Failure: Error { case startup, response, shutdown }

    static func main() async throws {
        let process = Process()
        let input = Pipe(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: CommandLine.arguments[1])
        process.arguments = ["--parent-pipe"]
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        guard !output.fileHandleForReading.availableData.isEmpty else { throw Failure.startup }

        var request = URLRequest(url: URL(string: "http://127.0.0.1:9473/v1/stats")!, timeoutInterval: 3)
        request.setValue("1", forHTTPHeaderField: "X-AirStats")
        let (data, response) = try await URLSession.shared.data(for: request)
        let reading = try RemoteReading.decode(data)
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.mimeType == "application/json",
              reading.os == .darwin, reading.cpu != nil, reading.memory != nil,
              reading.disk != nil, reading.uptime != nil else { throw Failure.response }

        try input.fileHandleForWriting.close()
        for _ in 0..<40 where process.isRunning {
            try await Task.sleep(for: .milliseconds(50))
        }
        guard !process.isRunning, process.terminationStatus == 0 else { throw Failure.shutdown }
        print("Packaged agent returned a valid snapshot and exited with its parent pipe.")
    }
}

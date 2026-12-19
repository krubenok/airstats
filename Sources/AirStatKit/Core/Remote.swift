import Foundation

public enum RemoteHost {
    public static let limit = 12
    public static let serveCommand = "tailscale serve --bg --https=9474 http://127.0.0.1:9473"

    /// Accept the text printed by Serve in the UI. Only a validated hostname
    /// is ever saved. Requests still use our fixed HTTPS port and endpoint.
    public static func fromAddress(_ input: String) -> String? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.hasPrefix("https://") { text.removeFirst(8) }
        if text.hasSuffix("/") { text.removeLast() }
        if text.hasSuffix("/v1/stats") { text.removeLast(9) }
        if text.hasSuffix(":9474") { text.removeLast(5) }
        if text.hasSuffix(".") { text.removeLast() }
        guard !text.contains(where: { $0.isWhitespace }) else { return nil }
        return normalize(text)
    }

    // Only accept a machine's full MagicDNS name. No arbitrary URL, port,
    // credentials or path can enter the request through imported settings.
    public static func normalize(_ input: String) -> String? {
        let host = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4, parts[2] == "ts", parts[3] == "net",
              parts.prefix(2).allSatisfy({ label in
                  (1...63).contains(label.utf8.count) && label.first != "-" && label.last != "-" &&
                  label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
              }) else { return nil }
        return host
    }
}

public struct RemoteReading: Decodable, Sendable, Equatable {
    public enum Platform: String, Decodable, Sendable {
        case darwin, linux, windows
    }

    public let version: Int
    public let os: Platform
    public let cpu: Double?
    public let memory: Double?
    public let disk: Double?
    public let uptime: UInt64?

    public static func decode(_ data: Data) throws -> Self {
        guard data.count <= 4096 else { throw URLError(.dataLengthExceedsMaximum) }
        let value = try JSONDecoder().decode(Self.self, from: data)
        let readings = [value.cpu, value.memory, value.disk].compactMap { $0 }
        guard value.version == 1, !readings.isEmpty || value.uptime != nil,
              readings.allSatisfy({ (0...1).contains($0) }) else { throw URLError(.badServerResponse) }
        return value
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

public enum RemoteClient {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 4
        config.timeoutIntervalForResource = 6
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()

    public static func fetch(_ name: String) async throws -> RemoteReading {
        guard let host = RemoteHost.normalize(name),
              let url = URL(string: "https://\(host):9474/v1/stats") else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.setValue("1", forHTTPHeaderField: "X-AirStats")
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              response.mimeType == "application/json",
              response.expectedContentLength <= 4096 else { throw URLError(.badServerResponse) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 4096 else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return try RemoteReading.decode(data)
    }
}

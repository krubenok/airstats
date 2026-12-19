import Foundation

/// One-shot operations, invoked off the main thread. No polling or CLI process
/// is needed between settings actions. Never pass user input to the CLI.
public struct TailscaleServe: Sendable {
    public enum Action: Sendable { case inspect, enable, disable }
    public struct State: Sendable {
        public let host: String
        public let configured: Bool
        public let owner: String?
    }

    public enum Failure: LocalizedError, Equatable {
        case missing, disconnected, invalid, conflict, changedAccount, command, approval(URL), unverified(String)
        public var errorDescription: String? {
            switch self {
            case .missing: return "Install Tailscale or use the manual setup instructions."
            case .disconnected: return "Connect Tailscale and check that MagicDNS is enabled, then try again."
            case .unverified: return "Tailscale accepted the change, but AirStats couldn’t verify it. Check Serve status or remove the route."
            case .invalid: return "Couldn’t verify Tailscale Serve. Check “tailscale serve status” in Terminal."
            case .conflict: return "Port 9474 has another configuration. Check Tailscale Serve before trying again."
            case .changedAccount: return "Switch back to the original Tailscale account to manage this route."
            case .command: return "Tailscale didn’t finish setup. Check Serve permissions and HTTPS, or use Terminal."
            case .approval: return "Approve Serve in Tailscale, then try again."
            }
        }
    }

    static let target = "http://127.0.0.1:9473"
    static let setup = ["serve", "--bg", "--https=9474", target]
    static let remove = setup + ["off"]
    private let run: @Sendable ([String]) throws -> Data

    public init() { run = { try Self.invoke($0) } }
    init(run: @escaping @Sendable ([String]) throws -> Data) { self.run = run }

    private struct Status: Decodable {
        struct Node: Decodable { let ID: String; let DNSName: String }
        let BackendState: String
        let node: Node
        enum CodingKeys: String, CodingKey { case BackendState, node = "Self" }
    }

    public func perform(_ action: Action, owner: String?) throws -> State {
        let data = try run(["status", "--json", "--peers=false"])
        guard let status = try? JSONDecoder().decode(Status.self, from: data),
              status.BackendState == "Running", !status.node.ID.isEmpty,
              let host = RemoteHost.normalize(String(status.node.DNSName.dropLast(
                status.node.DNSName.hasSuffix(".") ? 1 : 0))) else { throw Failure.disconnected }
        let node = status.node.ID
        if let owner, owner != node { throw Failure.changedAccount }

        func configured() throws -> Bool {
            try Self.matches(run(["serve", "status", "--json"]), host: host)
        }
        let active = try configured()
        switch action {
        case .enable where !active:
            _ = try run(Self.setup)
            guard (try? configured()) == true else { throw Failure.unverified(node) }
            return State(host: host, configured: true, owner: node)
        case .disable where active && owner == node:
            _ = try run(Self.remove)
            guard try !configured() else { throw Failure.invalid }
            return State(host: host, configured: false, owner: nil)
        default:
            // Never claim a pre-existing or manually configured endpoint.
            return State(host: host, configured: active, owner: active ? owner : nil)
        }
    }

    static func matches(_ data: Data, host: String) throws -> Bool {
        typealias Map = [String: Any]
        guard let root = try? JSONSerialization.jsonObject(with: data) as? Map else { throw Failure.invalid }
        let keys: Set<String> = ["TCP", "Web", "Foreground", "AllowFunnel", "Services"]
        guard keys.isSuperset(of: root.keys) else { throw Failure.invalid }
        func entries(_ config: Map, _ key: String) throws -> Map {
            guard let value = config[key] else { return [:] }
            guard let values = value as? Map else { throw Failure.invalid }
            return values
        }
        func port(_ config: Map) throws -> Bool {
            let tcp = try entries(config, "TCP")["9474"]
            let web = try entries(config, "Web").filter { $0.key.hasSuffix(":9474") }
            let funnel = try entries(config, "AllowFunnel")
            guard !funnel.contains(where: { $0.key.hasSuffix(":9474") && ($0.value as? Bool) != false })
            else { throw Failure.conflict }
            if tcp == nil && web.isEmpty { return false }
            guard let listener = tcp as? NSDictionary, listener.isEqual(to: ["HTTPS": true]),
                  web.count == 1, let route = web[host + ":9474"] as? NSDictionary,
                  route.isEqual(to: ["Handlers": ["/": ["Proxy": target]]]) else { throw Failure.conflict }
            return true
        }
        for value in try entries(root, "Foreground").values {
            guard let config = value as? Map, try !port(config) else { throw Failure.conflict }
        }
        return try port(root)
    }

    private static func invoke(_ arguments: [String]) throws -> Data {
        let paths = ["/Applications/Tailscale.app/Contents/MacOS/Tailscale",
                     "/opt/homebrew/bin/tailscale", "/usr/local/bin/tailscale"]
        guard let path = paths.first(where: FileManager.default.isExecutableFile(atPath:))
        else { throw Failure.missing }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(["TAILSCALE_BE_CLI": "1"]) { _, new in new }
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { throw Failure.missing }
        let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 10, execute: timeout)
        defer { timeout.cancel() }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw failure(output: data) }
        return data
    }

    // Only offer a clickable Tailscale approval URL. CLI diagnostics may
    // contain local paths, node identifiers or unrelated documentation URLs.
    static func failure(output: Data) -> Failure {
        for word in String(decoding: output, as: UTF8.self).split(whereSeparator: { $0.isWhitespace }) {
            if let url = URL(string: String(word)), url.scheme == "https",
               url.host == "login.tailscale.com", url.path.hasPrefix("/f/"),
               url.user == nil, url.password == nil, url.port == nil { return .approval(url) }
        }
        return .command
    }
}

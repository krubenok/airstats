import AppKit
import SwiftUI
import SystemConfiguration
import AirStatKit

struct NetworkExtras: Sendable {
    struct Flow: Identifiable, Sendable {
        let id: Int32
        let name: String
        let down, up: Double
    }

    static func connected() -> [String: Date] {
        guard let prefs = SCPreferencesCreate(nil, "AirStats" as CFString, nil),
              let services = SCNetworkServiceCopyAll(prefs) as? [SCNetworkService] else { return [:] }
        var active: [String: Date] = [:]
        for service in services {
            guard let interface = SCNetworkServiceGetInterface(service),
                  SCNetworkInterfaceGetInterfaceType(interface) == ("VPN" as CFString),
                  let id = SCNetworkServiceGetServiceID(service),
                  let name = SCNetworkServiceGetName(service),
                  let connection = SCNetworkConnectionCreateWithServiceID(nil, id, nil, nil),
                  SCNetworkConnectionGetStatus(connection) == .connected else { continue }
            let status = SCNetworkConnectionCopyExtendedStatus(connection) as? [String: Any]
            active[name as String] = status?["LastStatusChangeTime"] as? Date ?? .distantPast
        }
        return active
    }

    struct Counter: Sendable {
        let name: String
        let down, up: UInt64
    }

    typealias Counters = [Int32: Counter]

    static func counters(_ csv: String) -> Counters? {
        var lines = csv.split(whereSeparator: \.isNewline).makeIterator()
        guard lines.next()?.hasPrefix(",bytes_in,bytes_out") == true else { return nil }
        var result: Counters = [:]
        while let line = lines.next() {
            let fields = line.split(separator: ",", omittingEmptySubsequences: false)
            guard fields.count >= 3 else { continue }
            let end = fields.last?.isEmpty == true ? fields.count - 1 : fields.count
            guard end >= 3, let down = UInt64(fields[end-2]), let up = UInt64(fields[end-1]) else { continue }
            let process = fields[..<(end-2)].joined(separator: ",")
            guard let dot = process.lastIndex(of: "."),
                  let pid = Int32(process[process.index(after: dot)...]) else { continue }
            result[pid] = Counter(name: String(process[..<dot]), down: down, up: up)
        }
        return result
    }

    static func rates(from old: Counters, to new: Counters, elapsed: Double) -> [Flow] {
        guard elapsed.isFinite, elapsed > 0 else { return [] }
        var rows: [Flow] = []
        for (pid, current) in new {
            guard let previous = old[pid], previous.name == current.name,
                  current.down >= previous.down, current.up >= previous.up else { continue }
            let down = Double(current.down - previous.down) / elapsed
            let up = Double(current.up - previous.up) / elapsed
            if down + up > 0 {
                rows.append(Flow(id: pid, name: current.name, down: down, up: up))
            }
        }
        return Array(rows.sorted { $0.down + $0.up > $1.down + $1.up }.prefix(5))
    }

    // Exit immediately after one read. Waiting for a second sample inside
    // nettop keeps it processing every flow update throughout the interval.
    static func readCounters() -> Counters? {
        let command = Process()
        command.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
        command.arguments = ["-P", "-L", "1", "-n", "-J", "bytes_in,bytes_out"]
        let pipe = Pipe()
        command.standardOutput = pipe
        command.standardError = FileHandle.nullDevice
        do { try command.run() } catch { return nil }
        let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
        command.waitUntilExit()
        guard command.terminationStatus == 0 else { return nil }
        return counters(String(decoding: bytes, as: UTF8.self))
    }
}

/// Owned by the open dashboard. It never schedules work by itself. Switching
/// back within a refresh interval can reuse both the rows and the baseline.
actor NetworkProcessMeter {
    private let read: @Sendable () -> NetworkExtras.Counters?
    private var previous: (time: ContinuousClock.Instant, counters: NetworkExtras.Counters)?
    private var recent: [NetworkExtras.Flow]?
    private let interval: Duration = .seconds(3)

    init(read: @escaping @Sendable () -> NetworkExtras.Counters? = { NetworkExtras.readCounters() }) {
        self.read = read
    }

    func sample() async throws -> (rows: [NetworkExtras.Flow]?, next: ContinuousClock.Instant) {
        try Task.checkCancellation()
        if let previous, let recent, .now < previous.time + interval {
            return (recent, previous.time + interval)
        }
        if previous.map({ ContinuousClock.now - $0.time > interval * 2 }) ?? true {
            recent = nil
            guard let first = read() else { return unavailable() }
            previous = (.now, first)
            try Task.checkCancellation()
        }
        if let previous, previous.time + .milliseconds(160) > .now {
            try await Task.sleep(until: previous.time + .milliseconds(160), clock: .continuous)
        }
        try Task.checkCancellation()
        guard let last = previous, let current = read() else { return unavailable() }
        let now = ContinuousClock.now
        let delta = (now - last.time).components
        let seconds = Double(delta.seconds) + Double(delta.attoseconds) / 1e18
        let result = NetworkExtras.rates(from: last.counters, to: current, elapsed: seconds)
        previous = (now, current)
        recent = result
        return (result, now + interval)
    }

    private func unavailable() -> (rows: [NetworkExtras.Flow]?, next: ContinuousClock.Instant) {
        previous = nil
        recent = nil
        return (nil, .now + interval)
    }
}

struct NetworkInspector: View {
    let engine: MetricsEngine
    let settings: SettingsStore
    @Environment(\.rendersOffscreen) private var preview
    @State private var tunnels: [String: Date] = [:]
    let meter: NetworkProcessMeter
    @Environment(\.previewsExtraReadings) private var previewReadings
    @State private var expanded = false
    @State private var unavailable = false
    @State private var flows: [NetworkExtras.Flow]?
    private var format: MetricFormatter { .init(settings: settings.settings.general) }

    private static let examples: [NetworkExtras.Flow] = [
        .init(id: -1, name: "System", down: 9300, up: 0),
        .init(id: -2, name: "Browser", down: 5300, up: 1200),
        .init(id: -3, name: "Mail", down: 3200, up: 800),
        .init(id: -4, name: "Editor", down: 1100, up: 300),
        .init(id: -5, name: "Backup", down: 250, up: 500)
    ]
    var body: some View {
        let net = engine.network.value
        let primary = net?.interfaces.first { $0.name == net?.primaryInterfaceName }
        let wifi = net?.interfaces.first { $0.type == .wifi && $0.isActive }
        let link = primary ?? wifi
        let connections = preview ? ["Work VPN": Date().addingTimeInterval(-840), "Private network": Date().addingTimeInterval(-110000)] : tunnels
        let rows: [NetworkExtras.Flow]? = preview ? Self.examples : flows
        VStack(spacing: 7) {
            NetworkGraph(engine: engine, expanded: true).insetTile()
            VStack(alignment: .leading, spacing: 5) {
                Button { expanded.toggle() } label: {
                    HStack {
                        Label(link?.type.label ?? net?.connectionType.label ?? "Network",
                              systemImage: link?.type == .wifi ? "wifi" : "network")
                        Spacer()
                        if link?.type == .wifi, let signal = net?.wifi?.rssi {
                            Text("\(signal) dBm").foregroundStyle(.secondary)
                        }
                        Image(systemName: expanded || previewReadings ? "chevron.up" : "chevron.down")
                            .font(Design.Text.caption)
                    }.frame(minHeight: 22).contentShape(Rectangle())
                }
                .disabled(net == nil)
                .buttonStyle(.plain)
                .help("Transfers and interfaces")
                .accessibilityHint("Show or hide transfers and interfaces")
                .accessibilityValue(expanded || previewReadings ? "Expanded" : "Collapsed")
                if let net, expanded || previewReadings {
                    NetworkReadings(network: net)
                }
            }.insetTile()
            ForEach(connections.keys.sorted(), id: \.self) { key in
                HStack {
                    Label(key, systemImage: "lock.fill").lineLimit(1).help(key)
                    Spacer()
                    if let date = connections[key], date != .distantPast {
                        Text(format.compactUptime(max(0, -date.timeIntervalSinceNow))).fixedSize()
                    }
                }.insetTile()
            }
            VStack(alignment: .leading, spacing: 3) {
                heading("Public IP addresses")
                if let ip = net?.publicIP.value { Text(ip).textSelection(.enabled) }
                else if !settings.settings.general.fetchesPublicIP {
                    Button("Enable lookup via ipify.org") { settings.update { $0.general.fetchesPublicIP = true } }
                        .buttonStyle(.link)
                } else if let failure = net?.publicIP.failure, failure != .pending {
                    UnavailableNote(failure)
                } else { Text("Waiting for public address…").foregroundStyle(.secondary) }
            }.insetTile()
            VStack(alignment: .leading, spacing: 3) {
                heading("IP addresses")
                Text(link?.ipv4 ?? net?.localIPv4 ?? "—").textSelection(.enabled)
                if let v6 = link?.ipv6 { Text(v6).textSelection(.enabled).lineLimit(2).minimumScaleFactor(0.78) }
            }.insetTile()
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    heading("Processes")
                    Spacer()
                    Text("Upload").frame(width: 64, alignment: .trailing)
                    Text("Download").frame(width: 64, alignment: .trailing)
                }
                if let flows = rows {
                    if flows.isEmpty { Text("No traffic in this sample").foregroundStyle(.secondary) }
                    ForEach(flows) { flow in
                        HStack(spacing: 4) {
                            let app = preview ? nil : NSRunningApplication(processIdentifier: flow.id)
                            if let icon = app?.icon { Image(nsImage: icon).resizable().frame(width: 15,height: 15) }
                            else { Image(systemName: "terminal").frame(width: 15) }
                            let name = app?.localizedName ?? flow.name
                            Text(name).lineLimit(1).help(name)
                            Spacer(minLength: 2)
                            Text(format.networkRate(flow.up)).lineLimit(1)
                                .minimumScaleFactor(0.8).frame(width: 64, alignment: .trailing)
                            Text(format.networkRate(flow.down)).lineLimit(1)
                                .minimumScaleFactor(0.8).frame(width: 64, alignment: .trailing)
                        }.font(.system(size: 11.5))
                    }
                } else { Text(unavailable ? "Process counters unavailable" : "Measuring traffic…").foregroundStyle(.secondary) }
            }.insetTile()
            HStack {
                ForEach(Self.shortcuts, id: \.url) { shortcut in
                    Button { NSWorkspace.shared.open(shortcut.url) } label: {
                        Image(nsImage: shortcut.icon)
                            .resizable().frame(width: 21, height: 21)
                            .frame(maxWidth: .infinity, minHeight: 28)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).help(shortcut.label).accessibilityLabel(shortcut.label)
                }
            }.insetTile()
        }
        .font(.system(size: 12, weight: .medium))
        .task {
            guard !preview else { return }
            while !Task.isCancelled {
                do {
                    let sample = try await meter.sample()
                    try Task.checkCancellation()
                    flows = sample.rows
                    unavailable = sample.rows == nil
                    try await Task.sleep(until: sample.next, clock: .continuous)
                } catch { return }
            }
        }
        .task {
            guard !preview else { return }
            while !Task.isCancelled {
                let active = await Task.detached(priority: .utility) { NetworkExtras.connected() }.value
                guard !Task.isCancelled else { return }
                if tunnels != active { tunnels = active }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    // Resolving bundle URLs and icons on every traffic sample hits the filesystem.
    private static let shortcuts: [(url: URL, icon: NSImage, label: String)] =
        ["com.apple.ActivityMonitor", "com.apple.Terminal", "com.apple.systempreferences", "com.apple.Console"]
            .compactMap { id in
                guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
                return (url, NSWorkspace.shared.icon(forFile: url.path), "Open " + url.deletingPathExtension().lastPathComponent)
            }

    private func heading(_ label: String) -> some View {
        Text(label.uppercased()).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.accentColor)
    }
}

extension View {
    func insetTile() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 9).padding(.vertical, 6)
            .background(.primary.opacity(0.046), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.primary.opacity(0.09)))
    }
}

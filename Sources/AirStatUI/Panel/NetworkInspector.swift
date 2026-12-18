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

    static func parse(_ csv: String) -> [Flow] {
        var section = 0
        var rows: [Flow] = []
        for line in csv.split(separator: "\n") {
            if line.hasPrefix(",bytes_in,bytes_out") { section += 1; continue }
            guard section == 2 else { continue }
            let columns = line.split(separator: ",")
            guard columns.count >= 3, let dot = columns[0].lastIndex(of: "."),
                  let pid = Int32(columns[0][columns[0].index(after: dot)...]),
                  let down = Double(columns[1]), let up = Double(columns[2]),
                  down >= 0, up >= 0, down + up > 0 else { continue }
            rows.append(Flow(id: pid, name: String(columns[0][..<dot]), down: down, up: up))
        }
        return Array(rows.sorted { $0.down + $0.up > $1.down + $1.up }.prefix(5))
    }

    // Only while the network inspector is visible. Keep output in memory,
    // request aggregate process counters only, and never resolve remote names.
    static func traffic() -> [Flow] {
        let command = Process()
        command.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
        command.arguments = ["-P","-L","2","-s","1","-d","-n","-J","bytes_in,bytes_out"]
        let pipe = Pipe()
        command.standardOutput = pipe
        command.standardError = FileHandle.nullDevice
        do { try command.run() } catch { return [] }
        let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
        command.waitUntilExit()
        return parse(String(decoding: bytes, as: UTF8.self))
    }
}

struct NetworkInspector: View {
    let engine: MetricsEngine
    let settings: SettingsStore
    @Environment(\.rendersOffscreen) private var preview
    @State private var tunnels: [String: Date] = [:]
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
        let link = wifi ?? primary
        let connections = preview ? ["Work VPN": Date().addingTimeInterval(-840), "Private network": Date().addingTimeInterval(-110000)] : tunnels
        let rows: [NetworkExtras.Flow]? = preview ? Self.examples : flows
        VStack(spacing: 7) {
            CombinedOverview(engine: engine, settings: settings).networkGraph(expanded: true).insetTile()
            HStack {
                Label(link?.type.label ?? net?.connectionType.label ?? "Network",
                      systemImage: wifi != nil ? "wifi" : "network")
                Spacer()
                if let signal = net?.wifi?.rssi { Text("\(signal) dBm").foregroundStyle(.secondary) }
            }.insetTile()
            ForEach(connections.keys.sorted(), id: \.self) { key in
                HStack {
                    Label(key, systemImage: "lock.fill").lineLimit(1)
                    Spacer()
                    if let date = connections[key], date != .distantPast {
                        Text(format.compactUptime(max(0, -date.timeIntervalSinceNow)))
                    }
                }.insetTile()
            }
            VStack(alignment: .leading, spacing: 3) {
                heading("Public IP addresses")
                if let ip = net?.publicIP.value { Text(ip).textSelection(.enabled) }
                else if !settings.settings.general.fetchesPublicIP {
                    Button("Enable lookup via ipify.org") { settings.update { $0.general.fetchesPublicIP = true } }
                        .buttonStyle(.link)
                } else { Text("Waiting for public address…").foregroundStyle(.secondary) }
            }.insetTile()
            VStack(alignment: .leading, spacing: 3) {
                heading("IP addresses")
                Text(link?.ipv4 ?? net?.localIPv4 ?? "—").textSelection(.enabled)
                if let v6 = link?.ipv6 { Text(v6).textSelection(.enabled).lineLimit(2).minimumScaleFactor(0.78) }
            }.insetTile()
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    heading("Processes")
                    Spacer()
                    Text("↑").frame(width: 58)
                    Text("↓").frame(width: 58)
                }
                if let flows = rows {
                    if flows.isEmpty { Text("No traffic in this sample").foregroundStyle(.secondary) }
                    ForEach(flows) { flow in
                        HStack(spacing: 4) {
                            let app = preview ? nil : NSRunningApplication(processIdentifier: flow.id)
                            if let icon = app?.icon { Image(nsImage: icon).resizable().frame(width: 15,height: 15) }
                            else { Image(systemName: "terminal").frame(width: 15) }
                            Text(app?.localizedName ?? flow.name).lineLimit(1).truncationMode(.tail)
                            Spacer(minLength: 2)
                            Text(format.networkRate(flow.up, compact: true)).frame(width: 60, alignment: .trailing)
                            Text(format.networkRate(flow.down, compact: true)).frame(width: 60, alignment: .trailing)
                        }.font(.system(size: 11.5))
                    }
                } else { Text("Measuring traffic…").foregroundStyle(.secondary) }
            }.insetTile()
            HStack {
                ForEach(["com.apple.ActivityMonitor","com.apple.Terminal","com.apple.systempreferences","com.apple.Console"], id: \.self) { id in
                    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                        Button { NSWorkspace.shared.open(url) } label: {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                                .resizable().frame(width: 21,height: 21).frame(maxWidth: .infinity)
                        }.buttonStyle(.plain).help(url.deletingPathExtension().lastPathComponent)
                    }
                }
            }.insetTile()
        }
        .font(.system(size: 12, weight: .medium))
        .task {
            guard !preview else { return }
            while !Task.isCancelled {
                tunnels = await Task.detached(priority: .utility) { NetworkExtras.connected() }.value
                guard !Task.isCancelled else { return }
                flows = await Task.detached(priority: .utility) { NetworkExtras.traffic() }.value
                try? await Task.sleep(for: .seconds(2))
            }
        }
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

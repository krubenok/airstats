import AirStatKit
import SwiftUI

struct RemoteList: View {
    let hosts: [String]

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Label("Remote", systemImage: "network")
                Spacer()
                Self.columns(["CPU", "RAM", "Disk"])
            }.foregroundStyle(.secondary)
            ForEach(hosts, id: \.self) { host in
                RemoteRow(host: host)
            }
        }.font(.caption.weight(.medium)).monospacedDigit()
            .insetTile().padding(.horizontal, 9).padding(.bottom, 5)
    }

    static func columns(_ values: [String]) -> some View {
        ForEach(values.indices, id: \.self) { index in
            Text(values[index]).frame(width: 38, alignment: .trailing)
        }
    }
}

private struct RemoteRow: View {
    let host: String
    @Environment(\.rendersOffscreen) private var preview
    @State private var latest: RemoteReading?
    private static let fixture = try? RemoteReading.decode(Data(#"{"version":1,"os":"linux","cpu":0.17,"memory":0.65,"disk":0.94,"uptime":632100}"#.utf8))
    private var reading: RemoteReading? { preview ? Self.fixture : latest }
    @State private var failed = false

    private var values: [String] {
        [reading?.cpu, reading?.memory, reading?.disk].map { value in
            value.map { "\(Int(($0 * 100).rounded()))%" } ?? "—"
        }
    }

    private var detail: String {
        guard let reading else { return failed ? "Check Tailscale, port 9474 and the agent." : "Connecting…" }
        let system = switch reading.os {
        case .darwin: "macOS"
        case .linux: "Linux"
        case .windows: "Windows"
        }
        guard let up = reading.uptime else { return system }
        return "\(system) · Up \(up / 86400)d \(up / 3600 % 24)h \(up / 60 % 60)m"
    }

    var body: some View {
        HStack {
            Circle().fill(reading != nil ? Color.green : failed ? .orange : .secondary).frame(width: 6, height: 6)
            VStack(alignment: .leading, spacing: 1) {
                Text(host).lineLimit(1).truncationMode(.middle)
                if reading != nil {
                    Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }.frame(height: 30)
            Spacer(minLength: 0)
            if reading != nil {
                RemoteList.columns(values)
            } else {
                Text(failed ? "Unreachable" : "Connecting…").foregroundStyle(.secondary)
            }
        }
        .help(host + "\n" + detail)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(host + ", " + detail + (reading == nil ? "" : ", CPU \(values[0]), RAM \(values[1]), disk \(values[2])"))
        .task(id: host) {
            guard !preview else { return }
            var delay = 10
            while !Task.isCancelled {
                do {
                    let next = try await RemoteClient.fetch(host)
                    guard !Task.isCancelled else { return }
                    latest = next
                    failed = false
                    delay = 10
                } catch {
                    guard !Task.isCancelled else { return }
                    failed = true
                    latest = nil
                    delay = min(60, delay * 2)
                }
                try? await Task.sleep(for: .seconds(delay), tolerance: .seconds(1))
            }
        }
    }
}

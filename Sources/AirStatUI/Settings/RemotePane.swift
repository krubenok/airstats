import AirStatKit
import AppKit
import SwiftUI

/// Sharing is a per-device opt-in. Importing another computer's configuration
/// must never start a listener.
@MainActor @Observable
public final class RemoteSharing {
    public static let shared = RemoteSharing()
    private let key = "AirStats.shareOnThisMac"
    @ObservationIgnored private weak var engine: MetricsEngine?
    private var server: RemoteServer? {
        didSet { engine?.setSharing(server) }
    }
    private(set) var error: String?
    var enabled: Bool { server != nil }

    public func resume(engine: MetricsEngine) {
        self.engine = engine
        if UserDefaults.standard.bool(forKey: key) { setEnabled(true) }
    }

    public func stop() {
        server?.stop()
        server = nil
    }

    func setEnabled(_ value: Bool) {
        error = nil
        if !value {
            UserDefaults.standard.removeObject(forKey: key)
            stop()
            return
        }
        guard server == nil else { return }
        do {
            guard let core = RemoteServer.bundled else { throw RemoteServer.Failure.missingLibrary }
            try core.start()
            server = core
            UserDefaults.standard.set(true, forKey: key)
        } catch {
            UserDefaults.standard.removeObject(forKey: key)
            switch error {
            case RemoteServer.Failure.portInUse:
                self.error = "Port 9473 is in use. Stop the other agent and try again."
            case RemoteServer.Failure.missingLibrary:
                self.error = "Couldn’t load the monitoring library. Use the bundled AirStats app."
            default:
                self.error = "Couldn’t start sharing. Turn sharing on again to retry."
            }
        }
    }
}

struct RemotePane: View {
    let settings: SettingsStore
    @State private var input = ""
    private let sharing = RemoteSharing.shared
    private var hosts: [String] { settings.settings.remoteHosts }
    private var name: String? { RemoteHost.normalize(input) }

    var body: some View {
        Form {
            Section {
                ForEach(hosts, id: \.self) { host in
                    HStack {
                        Label(host, systemImage: "desktopcomputer").lineLimit(1).help(host)
                        Spacer()
                        ConnectionTest(host: host)
                        Button {
                            settings.update { $0.remoteHosts.removeAll { $0 == host } }
                        } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless).accessibilityLabel("Remove " + host)
                    }
                }
                if hosts.count < RemoteHost.limit {
                    HStack {
                        TextField("Machine", text: $input, prompt: Text("studio.example.ts.net"))
                            .labelsHidden().onSubmit(add)
                        Button("Add", action: add).disabled(name == nil || hosts.contains(name ?? ""))
                    }
                    if !input.isEmpty && name == nil {
                        Text("Enter the full machine name ending in .ts.net, without a URL or port.")
                            .foregroundStyle(.secondary)
                    } else if let name, hosts.contains(name) {
                        Text("This machine is already in the panel.").foregroundStyle(.secondary)
                    }
                }
            } header: { Text("Remote machines") } footer: {
                Text("AirStats checks these machines every 10 seconds while the menu panel is open. Each machine needs the agent and Tailscale Serve.")
            }
            Section {
                Toggle("Share this Mac’s readings", isOn: Binding(get: { sharing.enabled }, set: sharing.setEnabled))
                if let error = sharing.error { SettingsCaution(error) }
                if sharing.enabled {
                    Label("Listening on 127.0.0.1:9473", systemImage: "antenna.radiowaves.left.and.right")
                    Text("Run this command on this Mac to make readings available over your tailnet.")
                    HStack {
                        Text(RemoteHost.serveCommand).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        Spacer()
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(RemoteHost.serveCommand, forType: .string)
                        } label: { Image(systemName: "doc.on.doc") }
                        .help("Copy command").accessibilityLabel("Copy command")
                    }
                }
            } header: { Text("This Mac") } footer: {
                Text("Shares CPU, memory, disk usage and uptime with local users and anyone your tailnet permits on port 9474. Turning this off stops the listener. The Tailscale Serve configuration stays in place.")
            }
            Link("Tailscale Serve setup", destination: URL(string: "https://tailscale.com/docs/features/tailscale-serve")!)
        }.settingsFormStyle()
    }

    private func add() {
        guard let name, !hosts.contains(name), hosts.count < RemoteHost.limit else { return }
        settings.update { $0.remoteHosts.append(name) }
        input = ""
    }
}

private struct ConnectionTest: View {
    let host: String
    @State private var checking = false
    @State private var result: String?

    var body: some View {
        HStack {
            if let result { Text(result).foregroundStyle(.secondary).fixedSize() }
            Button(checking ? "Checking…" : "Test") { checking = true }
                .disabled(checking)
                .accessibilityLabel("Test connection to " + host)
        }
        .task(id: checking) {
            guard checking else { return }
            result = nil
            do {
                _ = try await RemoteClient.fetch(host)
                result = "Connected"
            } catch {
                result = "Unreachable"
            }
            checking = false
        }
    }
}

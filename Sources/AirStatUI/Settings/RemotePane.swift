import AirStatKit
import AppKit
import SwiftUI

/// Sharing is a per-device opt-in. Importing another computer's configuration
/// must never start a listener.
@MainActor @Observable
public final class RemoteSharing {
    public static let shared = RemoteSharing()
    private let key = "AirStats.shareOnThisMac"
    private var server: RemoteServer?
    private static let ownerKey = "AirStats.managedServeNode"
    private(set) var owner = UserDefaults.standard.string(forKey: RemoteSharing.ownerKey)
    private(set) var busy = false
    private(set) var host: String?
    private(set) var approval: URL?
    private(set) var routeError: String?
    private(set) var error: String?
    var enabled: Bool { server != nil }

    public func resume() {
        if UserDefaults.standard.bool(forKey: key) { start() }
    }

    public func stop() {
        server?.stop()
        server = nil
    }

    func configure(_ action: TailscaleServe.Action) {
        guard !busy else { return }
        let starting = action == .enable && !enabled
        busy = true
        approval = nil
        routeError = nil
        let existing = owner
        Task {
            defer { busy = false }
            do {
                if starting {
                    // Preflight before opening the local port. Recheck just before
                    // configuring Serve in case the listener took time to start.
                    let checked = try await Task.detached(priority: .userInitiated) {
                        try TailscaleServe().perform(.inspect, owner: existing)
                    }.value
                    start()
                    guard enabled else { return }
                    if checked.configured {
                        host = checked.host
                        return
                    }
                }
                let state = try await Task.detached(priority: .userInitiated) {
                    try TailscaleServe().perform(action, owner: existing)
                }.value
                owner = state.owner
                UserDefaults.standard.set(owner, forKey: Self.ownerKey)
                host = state.configured ? state.host : nil
                if action == .disable { turnOff() }
            } catch {
                host = nil
                if case TailscaleServe.Failure.approval(let url) = error { approval = url }
                routeError = error.localizedDescription
                if case TailscaleServe.Failure.unverified(let node) = error {
                    owner = node
                    UserDefaults.standard.set(node, forKey: Self.ownerKey)
                } else if starting { turnOff() }
                if action == .disable {
                    // Stopping local access must work even if Tailscale is offline.
                    turnOff()
                    routeError = "Local sharing stopped. The Serve route may still forward port 9474. " + error.localizedDescription
                }
            }
        }
    }

    func setEnabled(_ value: Bool) {
        guard !busy else { return }
        if value {
            start()
            if enabled { configure(.inspect) }
        } else if owner != nil {
            configure(.disable)
        } else {
            turnOff()
        }
    }

    private func turnOff() {
        UserDefaults.standard.removeObject(forKey: key)
        stop()
    }

    private func start() {
        error = nil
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
    @Binding var input: String
    private let sharing = RemoteSharing.shared
    private var hosts: [String] { settings.settings.remoteHosts }
    @State private var addressError: String?
    @FocusState private var editingAddress: Bool
    private var hasAddress: Bool { !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        Form {
            Section {
                ForEach(hosts, id: \.self) { host in
                    HStack {
                        Label(host, systemImage: "desktopcomputer")
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(host)
                            .contextMenu {
                                Button("Copy Machine Name") { copy(host) }
                            }
                        Spacer(minLength: 8)
                        ConnectionTest(host: host)
                        Button {
                            settings.update { $0.remoteHosts.removeAll { $0 == host } }
                        } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless).accessibilityLabel("Remove " + host).help("Remove " + host)
                    }
                }
                if hosts.count < RemoteHost.limit {
                    HStack {
                        TextField("Machine address", text: $input, prompt: Text("studio.example.ts.net"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .autocorrectionDisabled()
                            .focused($editingAddress)
                            .onSubmit(add)
                            .onChange(of: input) { _, _ in addressError = nil }
                            .accessibilityLabel("Remote machine address")
                        Button("Add", action: add)
                            .disabled(!hasAddress)
                    }
                    if let addressError {
                        SettingsCaution(addressError)
                    }
                } else {
                    Text("Remove a machine to add another.").foregroundStyle(.secondary)
                }
            } header: { Text("Remote machines") } footer: {
                Text("Enter a Tailscale machine name or Serve URL. AirStats checks these machines every 10 seconds while the menu panel is open.")
            }
            Section {
                Toggle("Share locally on this Mac", isOn: Binding(get: { sharing.enabled }, set: sharing.setEnabled))
                    .disabled(sharing.busy)
                if let error = sharing.error { SettingsCaution(error) }
                if sharing.busy {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text("Checking Tailscale…").foregroundStyle(.secondary)
                    }
                } else if let host = sharing.host, sharing.enabled {
                    LabeledContent {
                        copyButton(host, label: "Copy machine name")
                    } label: {
                        Label("Tailscale Serve configured", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Text(host).textSelection(.enabled)
                    }
                    if sharing.owner == nil {
                        Text("This route is managed outside AirStats. Turning off sharing stops only the local listener.")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Button { sharing.configure(.enable) } label: {
                        Label("Share via Tailscale", systemImage: "network")
                    }.buttonStyle(.borderedProminent)
                    if sharing.owner != nil {
                        Button("Remove AirStats Serve Route") { sharing.configure(.disable) }
                    }
                }
                if let error = sharing.routeError { SettingsCaution(error) }
                if let url = sharing.approval { Link("Approve in Tailscale", destination: url) }
                DisclosureGroup("Manual setup") {
                    Text("Turn on local sharing, then run this command in Terminal to forward HTTPS requests to 127.0.0.1:9473.")
                    HStack {
                        Text(RemoteHost.serveCommand).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        Spacer()
                        copyButton(RemoteHost.serveCommand, label: "Copy command")
                    }
                    Link("Tailscale Serve setup", destination: URL(string: "https://tailscale.com/docs/features/tailscale-serve")!)
                    if sharing.enabled {
                        Button("Check Serve Status") { sharing.configure(.inspect) }.disabled(sharing.busy)
                    }
                }
            } header: { Text("This Mac") } footer: {
                Text("Devices allowed by your tailnet on port 9474 can read CPU, memory, disk usage and uptime. Quitting AirStats leaves the Serve route in place. Turn off sharing to remove a route created by AirStats.")
            }
            .onAppear {
                if sharing.enabled || sharing.owner != nil { sharing.configure(.inspect) }
            }
        }.settingsFormStyle()
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func copyButton(_ text: String, label: String) -> some View {
        Button { copy(text) } label: { Image(systemName: "doc.on.doc") }
        .help(label).accessibilityLabel(label)
    }

    private func add() {
        guard hasAddress, hosts.count < RemoteHost.limit else { return }
        guard let name = RemoteHost.fromAddress(input) else {
            addressError = "Use a full .ts.net name or an HTTPS Serve URL on port 9474."
            editingAddress = true
            return
        }
        guard !hosts.contains(name) else {
            addressError = "This machine is already in the list."
            editingAddress = true
            return
        }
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

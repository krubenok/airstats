import SwiftUI
import AirStatKit

extension EnvironmentValues {
    @Entry var previewsExtraReadings = false
}

/// Keep the formatting and the extra rows out of the live view tree until requested.
struct InspectorReadings<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content
    @State private var expanded = false
    @Environment(\.previewsExtraReadings) private var preview

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Button { expanded.toggle() } label: {
                HStack {
                    Text(title).font(Design.Text.label.weight(.medium))
                    Spacer()
                    Image(systemName: expanded || preview ? "chevron.up" : "chevron.down")
                        .font(Design.Text.caption)
                }
                .frame(minHeight: 22)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(expanded || preview ? "Expanded" : "Collapsed")
            if expanded || preview { content() }
        }
    }
}

struct NetworkReadings: View {
    let network: NetworkSnapshot
    @Environment(\.metricFormatter) private var format

    var body: some View {
        Grid(horizontalSpacing: 8, verticalSpacing: 4) {
            GridRow {
                Text("Transfers").gridColumnAlignment(.leading)
                Text("Sent").gridColumnAlignment(.trailing)
                Text("Received").gridColumnAlignment(.trailing)
            }.foregroundStyle(.secondary)
            GridRow {
                Text("Session")
                Text(format.storage(network.sessionUploadBytes))
                Text(format.storage(network.sessionDownloadBytes))
            }
            GridRow {
                Text("Interfaces")
                Text(format.storage(network.totalUploadBytes))
                Text(format.storage(network.totalDownloadBytes))
            }
        }
        .font(Design.Text.value)
        .frame(maxWidth: .infinity)
        .help("Session totals cover sampled traffic. Interface counters can reset when a connection changes.")
        if let wifi = network.wifi {
            if let name = wifi.ssid { ReadoutRow("Wi-Fi", name).help(name) }
            if let channel = wifi.channel {
                ReadoutRow("Channel", String(channel) + (wifi.band.map { " · " + $0 } ?? ""))
            }
            if let speed = wifi.transmitRateMbps {
                ReadoutRow("Link rate", format.fixed(speed, decimals: 0) + " Mbps")
            }
        }
        ForEach(network.interfaces) { link in
            if link.isActive && link.type != .loopback {
                Divider()
                ReadoutRow(link.displayName, link.name)
                ReadoutRow("Upload", format.networkRate(link.uploadBytesPerSecond))
                ReadoutRow("Download", format.networkRate(link.downloadBytesPerSecond))
                if let ip = link.ipv4 { Text(ip).textSelection(.enabled) }
                if let ip = link.ipv6 { Text(ip).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            }
        }
    }
}

struct PowerReadings: View {
    let power: PowerSnapshot
    @Environment(\.metricFormatter) private var format

    var body: some View {
        if let watts = power.systemWatts { ReadoutRow("System power", format.watts(watts)) }
        if let watts = power.batteryWatts {
            ReadoutRow(watts < 0 ? "Discharging" : watts > 0 ? "Charging" : "Battery power", format.watts(watts))
        }
        if power.isOptimizedChargingPaused { ReadoutRow("Charging", "On hold") }
        if let temperature = power.temperatureCelsius { ReadoutRow("Battery temperature", format.temperature(temperature)) }
        if let volts = power.voltage { ReadoutRow("Voltage", format.fixed(volts, decimals: 2) + " V") }
        if let current = power.amperage { ReadoutRow("Current", format.fixed(current, decimals: 0) + " mA") }
        if let capacity = power.currentCapacitymAh { ReadoutRow("Remaining", format.count(capacity) + " mAh") }
        if let capacity = power.maxCapacitymAh { ReadoutRow("Full capacity", format.count(capacity) + " mAh") }
        if let capacity = power.designCapacitymAh { ReadoutRow("Design capacity", format.count(capacity) + " mAh") }
    }
}

struct StorageReadings: View {
    let disk: DiskSnapshot
    @Environment(\.metricFormatter) private var format

    var body: some View {
        PanelDetailGrid(entries: [
            PanelDetailEntry("Read IOPS", format.fixed(disk.readOpsPerSecond, decimals: 1)),
            PanelDetailEntry("Write IOPS", format.fixed(disk.writeOpsPerSecond, decimals: 1)),
            PanelDetailEntry("Total read", format.storage(disk.totalReadBytes)),
            PanelDetailEntry("Total written", format.storage(disk.totalWriteBytes))
        ])
        ForEach(disk.volumes) { volume in
            Divider()
            ReadoutRow(volume.name, volume.fileSystem ?? volume.path).help(volume.path)
            VolumeCapacity(volume: volume)
        }
    }
}

private struct VolumeCapacity: View {
    let volume: VolumeInfo
    @Environment(\.metricFormatter) private var format
    @Environment(\.previewsExtraReadings) private var preview
    @State private var estimate: UInt64?

    var body: some View {
        let bytes = preview ? volume.purgeableBytes : estimate
        VStack(alignment: .leading, spacing: 5) {
            ReadoutRow("Free", format.storage(volume.freeBytes))
            if let bytes, bytes > 0 {
                let extra = min(bytes, volume.usedBytes)
                ReadoutRow("Purgeable", format.storage(extra))
                ReadoutRow("Available including purgeable", format.storage(volume.freeBytes + extra))
            }
        }
        .task(id: volume.path) {
            guard !preview else { return }
            estimate = nil
            let result = await PurgeableSpace.shared.bytes(for: volume)
            guard !Task.isCancelled else { return }
            estimate = result
        }
    }
}

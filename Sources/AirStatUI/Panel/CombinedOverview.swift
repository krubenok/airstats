import SwiftUI
import AirStatKit

/// One material behind the panel. The individual tiles are just fills and strokes.
struct CombinedOverview: View {
    let engine: MetricsEngine
    let settings: SettingsStore
    private var format: MetricFormatter { .init(settings: settings.settings.general) }
    private let pink = Color(red: 0.969, green: 0.31, blue: 0.62)
    private let blue = Color(red: 0.08, green: 0.52, blue: 1)

    var body: some View {
        VStack(spacing: 7) {
            cores.tile()
            bandwidth.tile()
            HStack {
                dial("Pressure", engine.memory.value?.pressureFraction)
                Divider().frame(height: 42)
                dial("Memory", engine.memory.value?.usedFraction, composition: engine.memory.value)
            }.tile()
            storage.tile()
            sensors.tile()
            if let p = engine.power.value, p.hasBattery {
                HStack {
                    Image(systemName: p.isCharging ? "battery.100.bolt" : "battery.\(Int(((p.percentage ?? 0) / 25).rounded()) * 25)")
                    Text(p.isCharging ? "Charging" : p.isPluggedIn ? "Power adapter" : "Battery")
                    Spacer()
                    Text(p.percentage.map { format.percentValue($0) } ?? "—").bold()
                }.tile()
            }
            TimelineView(.everyMinute) { time in
                HStack {
                    Image(systemName: "globe")
                    Text("UTC")
                    Spacer()
                    Text(time.date, format: .dateTime.hour().minute())
                        .environment(\.timeZone, TimeZone(secondsFromGMT: 0)!)
                        .bold()
                }
            }.tile()
        }
        .font(.system(size: 13, weight: .medium))
        .monospacedDigit()
        .padding(.horizontal, 10)
        .padding(.top, 5)
    }

    private var cores: some View {
        let cpu = engine.cpu.value
        return VStack(spacing: 5) {
            HStack(spacing: 4) {
                if let cpu {
                    ForEach(cpu.perCore.indices, id: \.self) { i in
                        let efficient = cpu.coreKinds.indices.contains(i) && cpu.coreKinds[i] == .efficiency
                        ring(cpu.perCore[i].busy, efficient ? pink : blue, width: 3)
                            .aspectRatio(1, contentMode: .fit)
                            .help("Core \(i + 1) · \(format.percent(cpu.perCore[i].busy))")
                    }
                }
            }.frame(height: 19)
            row("Efficiency cores", cpu?.efficiencyBusy, pink)
            row("Performance cores", cpu?.performanceBusy, blue)
        }
    }

    private func row(_ label: String, _ fraction: Double?, _ color: Color) -> some View {
        HStack {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(fraction.map { format.percent($0) } ?? "—")
        }
    }

    private var bandwidth: some View {
        let n = engine.network.value
        let up = engine.history.values(.networkUpload).suffix(80)
        let down = engine.history.values(.networkDownload).suffix(80)
        let peak = max(1, up.max() ?? 0, down.max() ?? 0)
        return VStack(spacing: 6) {
            HStack {
                rate("Upload", n?.uploadBytesPerSecond, pink)
                rate("Download", n?.downloadBytesPerSecond, blue)
            }
            Canvas { ctx, size in
                let mid = size.height / 2
                for (series, color, sign) in [(up, pink, -1.0), (down, blue, 1.0)] {
                    var bars = Path()
                    for (i, sample) in series.reversed().enumerated() {
                        let h = mid * CGFloat(sample / peak)
                        bars.addRect(CGRect(x: size.width * CGFloat(79-i)/80,
                            y: sign < 0 ? mid-h : mid, width: size.width/80-1, height: h))
                    }
                    ctx.fill(bars, with: .color(color))
                }
            }.frame(height: 44)
        }
    }

    private func rate(_ title: String, _ value: Double?, _ color: Color) -> some View {
        VStack(spacing: 1) {
            Text(value.map { format.networkRate($0) } ?? "—").font(.system(size: 17, weight: .semibold))
            Text(title).font(.caption).foregroundStyle(color)
        }.frame(maxWidth: .infinity)
    }

    private func ring(_ fraction: Double, _ color: Color, width: CGFloat) -> some View {
        ZStack {
            Circle().strokeBorder(.primary.opacity(0.13), lineWidth: width)
            Circle().inset(by: width/2).trim(from: 0, to: min(max(fraction, 0), 1))
                .stroke(color, lineWidth: width).rotationEffect(.degrees(-90))
        }
    }

    private func dial(_ title: String, _ value: Double?, text: String? = nil,
                      composition: MemorySnapshot? = nil) -> some View {
        let size: CGFloat = text == nil ? 89 : 76
        return ZStack {
            ring(value ?? 0, blue, width: 4)
            if let m = composition, m.totalBytes > 0 {
                let end = m.usedFraction
                let start = max(0, end - Double(m.compressedBytes)/Double(m.totalBytes))
                let wired = max(0, start - Double(m.wiredBytes)/Double(m.totalBytes))
                Circle().inset(by: 2).trim(from: wired, to: start).stroke(pink, lineWidth: 4).rotationEffect(.degrees(-90))
                Circle().inset(by: 2).trim(from: start, to: end).stroke(.yellow, lineWidth: 4).rotationEffect(.degrees(-90))
            }
            VStack(spacing: 1) {
                Text(text ?? value.map { format.percent($0) } ?? "—")
                    .font(.system(size: text == nil ? 21 : 15, weight: .semibold, design: .rounded))
                Text(title).font(.caption2).foregroundStyle(.secondary)
            }
        }.frame(width: size, height: size).frame(maxWidth: .infinity)
    }

    private var storage: some View {
        let v = engine.disk.value?.rootVolume
        return HStack {
            ring(v?.usedFraction ?? 0, blue, width: 3).frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(v?.name ?? "Startup disk").foregroundStyle(.secondary)
                Text(v.map { format.storage($0.availableBytes) + " available" } ?? "—")
            }
            Spacer()
            if let d = engine.disk.value {
                VStack {
                    Circle().fill(pink.opacity(d.writeBytesPerSecond > 0 ? 1 : 0.2))
                    Circle().fill(blue.opacity(d.readBytesPerSecond > 0 ? 1 : 0.2))
                }.frame(width: 8).help("Write · Read")
            }
        }
    }

    private var sensors: some View {
        let t = engine.thermal.value
        let fan = t?.fans.compactMap(\.loadFraction).max()
        return HStack {
            dial("CPU", t?.cpuCelsius.map { $0/100 }, text: format.temperature(t?.cpuCelsius))
            dial("GPU", t?.gpuCelsius.map { $0/100 }, text: format.temperature(t?.gpuCelsius))
            dial("Fans", fan, text: fan.map { format.percent($0) } ?? format.rpm(t?.fans.first?.currentRPM))
        }
    }
}

private extension View {
    func tile() -> some View {
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        return padding(.horizontal, 13).padding(.vertical, 9)
            .background(.primary.opacity(0.045), in: shape)
            .overlay(shape.strokeBorder(.primary.opacity(0.075)))
    }
}

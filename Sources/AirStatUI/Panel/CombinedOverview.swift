import SwiftUI
import AirStatKit

/// One material behind the panel. The individual tiles are just fills and strokes.
struct CombinedOverview: View {
    let engine: MetricsEngine
    let settings: SettingsStore
    private var format: MetricFormatter { .init(settings: settings.settings.general) }
    private let pink = Color(red: 0.969, green: 0.31, blue: 0.62)
    private let blue = Color(red: 0.08, green: 0.52, blue: 1)

    @Environment(\.rendersOffscreen) private var preview
    @State private var inspector = CardInspector()
    @State private var clocks = ChipClocks()
    private func tile<V: View>(_ card: DashboardCard, @ViewBuilder _ content: @escaping () -> V) -> some View {
        DashboardTile(card: card, inspector: inspector, engine: engine, settings: settings, content: content)
    }

    var body: some View {
        VStack(spacing: 7) {
            tile(.cpu) { cores }
            tile(.network) { networkGraph(expanded: false) }
            tile(.memory) {
                HStack {
                    dial("Pressure", engine.memory.value?.pressureFraction)
                    dial("Memory", engine.memory.value?.usedFraction, composition: engine.memory.value)
                }
            }
            tile(.disk) { storage }
            tile(.sensors) { sensors }
            if let p = engine.power.value, p.hasBattery {
                tile(.battery) {
                    VStack(spacing: 4) {
                        HStack {
                            Text("BATTERY").foregroundStyle(.secondary)
                            if let charge = p.percentage { Text(format.percentValue(charge)) }
                            Spacer()
                            if p.isCharging, let toFull = p.timeToFull { Text(format.duration(toFull) + " to full") }
                            else if !p.isPluggedIn, let time = p.timeToEmpty { Text(format.duration(time) + " remaining") }
                            else { Text(p.isPluggedIn ? "Power adapter" : "Battery power") }
                        }.font(.system(size: 11, weight: .medium))
                        if let charge = p.percentage {
                            ProgressView(value: charge, total: 100).tint(blue)
                        }
                    }
                }
            }
            tile(.clock) {
                TimelineView(.everyMinute) { time in
                    HStack {
                        VStack(alignment: .leading) {
                            Text("UTC")
                            Text(Self.offset(time.date)).foregroundStyle(.secondary)
                        }.font(.system(size: 12))
                        Spacer()
                        Text(Self.utc(time.date))
                            .font(.system(size: 23, weight: .light))
                    }
                }
            }
        }
        .font(.system(size: 12, weight: .medium))
        .monospacedDigit()
        .padding(.horizontal, 8)
        .padding(.top, 4)
        .onDisappear { inspector.close(); engine.setOverviewVisible(false) }
        .task {
            guard !preview else { return }
            engine.setOverviewVisible(true)
            let source = ClockSampler()
            while !Task.isCancelled {
                clocks = await source.read()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    static func utc(_ date: Date, weekday: Bool = false) -> String {
        var style = Date.FormatStyle.dateTime.hour().minute()
        if weekday { style = style.weekday() }
        style.timeZone = TimeZone(secondsFromGMT: 0)!
        return style.format(date)
    }

    static func offset(_ date: Date) -> String {
        let m = -TimeZone.current.secondsFromGMT(for: date)/60
        if m == 0 { return "Local time" }
        let delta = abs(m) == 60 ? "1 hour" : abs(m)%60 == 0 ? "\(abs(m)/60) hours" : "\(abs(m)/60)h \(abs(m)%60)m"
        return delta + (m > 0 ? " ahead" : " behind")
    }

    private var cores: some View {
        let cpu = engine.cpu.value
        return VStack(spacing: 5) {
            if let cpu, !cpu.perCore.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 8), spacing: 4) {
                    ForEach(cpu.perCore.indices, id: \.self) { i in
                        let efficient = cpu.coreKinds.indices.contains(i) && cpu.coreKinds[i] == .efficiency
                        ring(cpu.perCore[i].busy, efficient ? pink : blue, width: 3)
                            .frame(width: 27, height: 27)
                            .help("Core \(i + 1) · \(format.percent(cpu.perCore[i].busy))")
                    }
                }
                let efficiency = cpu.efficiencyBusy
                let performance = cpu.performanceBusy
                if efficiency == nil && performance == nil {
                    row("CPU", cpu.total.busy, blue)
                } else {
                    row("Efficiency cores", efficiency, pink)
                    row("Performance cores", performance, blue)
                }
            } else {
                Text("CPU")
                Text(engine.cpu.failure?.message ?? "Waiting for CPU readings…")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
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

    func networkGraph(expanded: Bool) -> some View {
        let n = engine.network.value
        let count = 80
        let up = engine.history[.networkUpload].recentValues(count)
        let down = engine.history[.networkDownload].recentValues(count)
        let uploadPeak = up.max() ?? 0
        let downloadPeak = down.max() ?? 0
        let peak = max(1, uploadPeak, downloadPeak)
        return VStack(spacing: 6) {
            HStack {
                rate("Upload", n?.uploadBytesPerSecond, pink)
                rate("Download", n?.downloadBytesPerSecond, blue)
            }
            Canvas { ctx, size in
                let mid = size.height / 2
                let slot = size.width / CGFloat(count)
                for (series, color, sign) in [(up, pink, -1.0), (down, blue, 1.0)] {
                    var bars = Path()
                    for (i, sample) in series.reversed().enumerated() {
                        guard sample > 0 else { continue }
                        let h = mid * CGFloat(sample / peak)
                        bars.addRect(CGRect(x: slot * CGFloat(count - 1 - i),
                            y: sign < 0 ? mid-h : mid, width: max(0, slot - 1), height: h))
                    }
                    ctx.fill(bars, with: .color(color))
                }
            }.frame(height: expanded ? 78 : 43)
            .overlay {
                if up.isEmpty && down.isEmpty {
                    Text(engine.network.failure?.message ?? "Collecting samples…")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if expanded && (!up.isEmpty || !down.isEmpty) {
                HStack {
                    Text("↑ Peak " + format.networkRate(Double(uploadPeak)))
                    Spacer(minLength: 4)
                    Text("↓ Peak " + format.networkRate(Double(downloadPeak)))
                }.lineLimit(1).minimumScaleFactor(0.8).font(.caption).foregroundStyle(.secondary).help("Peak rates over the visible interval")
            }
        }
    }

    private func rate(_ title: String, _ value: Double?, _ color: Color) -> some View {
        VStack(spacing: 1) {
            Text(value.map { format.networkRate($0) } ?? "—").font(.system(size: 17, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.75)
            HStack(spacing: 3) { Circle().fill(color).frame(width: 8, height: 8); Text(title).font(.caption).foregroundStyle(.secondary) }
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
                      clock: Double? = nil, composition: MemorySnapshot? = nil) -> some View {
        let size: CGFloat = text == nil ? 96 : 78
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
                Text(title.uppercased()).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                if let clock { Text(String(format: "%.2f GHz", clock)).font(.system(size: 10)).foregroundStyle(.secondary) }
            }
            .lineLimit(1).minimumScaleFactor(0.75).frame(width: size - 14)
        }.frame(width: size, height: size).frame(maxWidth: .infinity)
    }

    private var storage: some View {
        let v = engine.disk.value?.rootVolume
        let occupied = v.flatMap { volume -> Double? in
            guard volume.totalBytes > 0 else { return nil }
            return max(0, 1 - Double(volume.availableBytes) / Double(volume.totalBytes))
        }
        return HStack {
            ring(occupied ?? 0, blue, width: 2).frame(width: 36, height: 36)
                .overlay(Text(occupied.map { format.percent($0) } ?? "—")
                    .font(.system(size: 10)).lineLimit(1).minimumScaleFactor(0.8).padding(4))
            VStack(alignment: .leading, spacing: 2) {
                Text(v?.name ?? "Startup disk").foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).help(v?.name ?? "Startup disk")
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
            dial("CPU", t?.cpuCelsius.map { $0/100 }, text: format.temperature(t?.cpuCelsius), clock: clocks.cpu)
            dial("GPU", t?.gpuCelsius.map { $0/100 }, text: format.temperature(t?.gpuCelsius), clock: clocks.gpu)
            dial("Fans", fan, text: fan.map { format.percent($0) } ?? format.rpm(t?.fans.first?.currentRPM))
        }
    }
}

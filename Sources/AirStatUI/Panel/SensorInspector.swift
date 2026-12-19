import SwiftUI
import AirStatKit

enum InstrumentInk {
    static let pink = Color(red: 0.969, green: 0.31, blue: 0.62)
    static let blue = Color(red: 0.08, green: 0.52, blue: 1)
}

struct InspectorTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased()).font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Color.blue).accessibilityAddTraits(.isHeader)
    }
}

struct SensorInspector: View {
    let engine: MetricsEngine
    let settings: SettingsStore
    @Environment(\.metricFormatter) private var format
    @State private var temperatureRange: HistoryRange? = .recent
    @State private var gpuRange: HistoryRange? = .recent
    private let pink = InstrumentInk.pink
    private let blue = InstrumentInk.blue

    var body: some View {
        VStack(spacing: 7) {
            MetricContent(engine.thermal) { t in
                temperatures(t)
                if !t.fans.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 12)], spacing: 8) {
                        ForEach(t.fans) { fan in
                            HStack(spacing: 8) {
                                Image(systemName: "fanblades.fill").font(.system(size: 21))
                                    .foregroundStyle(fan.currentRPM > 0 ? blue : .secondary)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(fan.name).lineLimit(1).help(fan.name).font(.system(size: 11)).foregroundStyle(.secondary)
                                    Text(format.rpm(fan.currentRPM)).lineLimit(1).minimumScaleFactor(0.8).font(.system(size: 14, weight: .medium))
                                }
                            }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
                        }
                    }.padding(.vertical, 2).insetTile()
                }
                if !t.sensors.isEmpty { probes(t.sensors) }
            }
            MetricContent(engine.gpu) { snapshot in
                if let gpu = snapshot.primary { graphics(gpu) }
            }
        }.font(.system(size: 12, weight: .medium)).monospacedDigit()
    }

    private func temperatures(_ t: ThermalSnapshot) -> some View {
        VStack(spacing: 7) {
            HStack {
                InspectorTitle("Temperature")
                Spacer()
                Text(t.pressure.label).font(.system(size: 11)).foregroundStyle(.secondary)
                Circle().fill(t.pressure == .nominal ? Color.green : .orange).frame(width: 7, height: 7)
            }.help("Thermal pressure")
            if t.cpuCelsius != nil || t.gpuCelsius != nil {
                HStack {
                    reading("CPU", t.cpuCelsius, pink)
                    reading("GPU", t.gpuCelsius, blue)
                }
                if settings.settings.panel.showsHistoryChart {
                    let hasCPU = t.cpuCelsius != nil
                    let pair = hasCPU && t.gpuCelsius != nil
                    HistoryChart(ModuleHistory(hasCPU ? .cpuTemperature : .gpuTemperature,
                        secondary: pair ? .gpuTemperature : nil, glyphs: ("CPU", "GPU"), domain: 20...105),
                        history: engine.history, day: engine.dayHistory, settings: settings.settings.charts,
                        tint: hasCPU ? pink : blue, secondaryTint: blue,
                        band: (hasCPU ? pink : blue).opacity(0.13), height: 58, range: $temperatureRange)
                }
            } else if let reason = t.sensorsUnavailableReason {
                Text(reason).foregroundStyle(.secondary)
            }
        }.padding(.vertical, 2).insetTile()
    }

    private func reading(_ title: String, _ temperature: Double?, _ ink: Color) -> some View {
        VStack(spacing: 0) {
            Text(format.temperature(temperature)).font(.system(size: 23, weight: .medium))
            HStack(spacing: 4) {
                Circle().fill(ink).frame(width: 8, height: 8)
                Text(title).foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
    }

    private func track(_ amount: Double, _ ink: Color) -> some View {
        GeometryReader { proxy in
            Capsule().fill(.primary.opacity(0.11)).overlay(alignment: .leading) {
                Capsule().fill(ink).frame(width: proxy.size.width * min(1, max(0, amount)))
            }
        }.frame(height: 4).accessibilityHidden(true)
    }

    private func probes(_ sensors: [TemperatureSensor]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            InspectorTitle("Sensors")
            ForEach(sensors) { s in
                HStack(spacing: 7) {
                    Text(s.name).lineLimit(1).minimumScaleFactor(0.85).help(s.name)
                    Spacer(minLength: 0)
                    track(s.celsius / 100, s.category == .cpu ? pink : blue)
                        .frame(width: 72).help("Scale 0–100 °C")
                    Text(format.temperature(s.celsius)).lineLimit(1).minimumScaleFactor(0.85).frame(width: 54, alignment: .trailing)
                }.accessibilityElement(children: .combine)
            }
        }.padding(.vertical, 2).insetTile()
    }

    private func graphics(_ gpu: GPUDevice) -> some View {
        VStack(spacing: 7) {
            HStack {
                InspectorTitle("GPU")
                Text(gpu.name).foregroundStyle(.secondary).lineLimit(1).help(gpu.name)
                Spacer()
                Text(gpu.utilization.map { format.percent($0) } ?? "—")
            }
            if settings.settings.panel.showsHistoryChart, gpu.utilization != nil {
                HistoryChart(ModuleHistory(.gpuUtilization), history: engine.history,
                    day: engine.dayHistory, settings: settings.settings.charts,
                    tint: blue, band: blue.opacity(0.15), height: 44, range: $gpuRange)
            }
            if let used = gpu.vramUsedBytes {
                HStack {
                    Text(gpu.memoryLabel).foregroundStyle(.secondary)
                    if let total = gpu.vramTotalBytes, total > 0 {
                        track(Double(used)/Double(total), blue)
                        Text(format.memory(used) + " of " + format.memory(total)).fixedSize()
                    } else {
                        Spacer()
                        Text(format.memory(used))
                    }
                }
            }
            if gpu.rendererUtilization != nil || gpu.tilerUtilization != nil {
                HStack {
                    Text("Renderer").foregroundStyle(.secondary)
                    Text(gpu.rendererUtilization.map { format.percent($0) } ?? "—")
                    Spacer()
                    Text("Tiler").foregroundStyle(.secondary)
                    Text(gpu.tilerUtilization.map { format.percent($0) } ?? "—")
                }
            }
        }.padding(.vertical, 2).insetTile()
    }
}

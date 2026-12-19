import SwiftUI
import Foundation
import AirStatKit

struct ClockInspector: View {
    let now: Date
    let settings: SettingsStore
    @State private var shift = 0
    @State private var adding = false
    @State private var hovered: Int?
    private let utc = TimeZone(secondsFromGMT: 0)!
    private let local = TimeZone.autoupdatingCurrent

    private func text(_ date: Date, _ zone: TimeZone, _ style: Date.FormatStyle) -> String {
        var style = style
        style.timeZone = zone
        return style.format(date)
    }

    static func instant(_ now: Date, hours: Int) -> Date {
        // Elapsed hours keep both instances of the repeated hour at DST fall-back.
        now.addingTimeInterval(TimeInterval(hours) * 3600)
    }

    var body: some View {
        let selected = Self.instant(now, hours: shift)
        VStack(spacing: 7) {
            HStack(spacing: 0) {
                face("Local", selected, local, InstrumentInk.pink)
                Divider().frame(height: 112)
                face("UTC", selected, utc, InstrumentInk.blue)
            }.padding(.vertical, 5).insetTile()
            if adding || !settings.settings.panel.worldClocks.isEmpty {
                WorldClocks(date: selected, settings: settings, adding: $adding)
            }
            VStack(spacing: 3) {
                HStack(spacing: 6) {
                    Button { adding.toggle() } label: {
                        Image(systemName: adding ? "xmark.circle" : "plus.circle")
                            .font(.system(size: 15)).foregroundStyle(Color.accentColor)
                            .frame(width: 24, height: 24).contentShape(Rectangle())
                    }
                    .disabled(!adding && settings.settings.panel.worldClocks.count >= PanelSettings.maximumClocks)
                    .help(adding ? "Cancel" : "Add a world clock")
                    .accessibilityLabel(adding ? "Cancel" : "Add a world clock")
                    InspectorTitle(CombinedOverview.offset(selected))
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Spacer()
                    step(-1)
                    Button { shift = 0 } label: {
                        Text("Now").frame(minHeight: 24).contentShape(Rectangle())
                    }.disabled(shift == 0)
                        .help("Return to the current time")
                    step(1)
                }.buttonStyle(.plain).padding(.horizontal, 5).padding(.bottom, 3)
                ForEach(-3...3, id: \.self) { delta in
                    let date = Self.instant(selected, hours: delta)
                    Button { shift += delta } label: {
                        HStack(spacing: 0) {
                            time(date, local)
                            Image(systemName: "arrow.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(delta == 0 ? Color.white : .secondary)
                                .frame(width: 26)
                            time(date, utc)
                        }
                        .padding(.horizontal, 6).frame(height: 24)
                        .foregroundStyle(delta == 0 ? Color.white : .primary)
                        .background(delta == 0 ? Color(red: 0.02, green: 0.4, blue: 0.89) : .primary.opacity(hovered == delta ? 0.08 : 0),
                                    in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .onHover { inside in
                            if inside { hovered = delta } else if hovered == delta { hovered = nil }
                        }
                        .accessibilityLabel("Local \(text(date, local, .dateTime.weekday().hour().minute().timeZone())), UTC \(CombinedOverview.utc(date, weekday: true))")
                        .accessibilityAddTraits(delta == 0 ? .isSelected : [])
                }
            }.padding(.vertical, 2).insetTile()
        }.font(.system(size: 12, weight: .medium)).monospacedDigit()
    }

    private func step(_ delta: Int) -> some View {
        Button { shift += delta } label: {
            Image(systemName: delta < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 11, weight: .bold)).frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }.accessibilityLabel(delta < 0 ? "Previous hour" : "Next hour")
    }

    private func time(_ date: Date, _ zone: TimeZone) -> some View {
        HStack(spacing: 3) {
            Text(text(date, zone, .dateTime.weekday())).opacity(0.78)
            Spacer(minLength: 2)
            Text(text(date, zone, .dateTime.hour().minute()))
        }.padding(.horizontal, 5).frame(maxWidth: .infinity).lineLimit(1).minimumScaleFactor(0.8)
    }

    private func face(_ label: String, _ date: Date, _ zone: TimeZone, _ ink: Color) -> some View {
        let parts = Calendar.current.dateComponents(in: zone, from: date)
        let minutes = Double(parts.minute ?? 0)
        let hours = Double(parts.hour ?? 0) + minutes / 60
        return VStack(spacing: 3) {
            Text(label.uppercased()).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            Canvas { ctx, size in
                ctx.translateBy(x: size.width/2, y: size.height/2)
                let rim = Path(ellipseIn: CGRect(x: -32, y: -32, width: 64, height: 64))
                ctx.fill(rim, with: .color(.primary.opacity(0.055)))
                ctx.stroke(rim, with: .color(.primary.opacity(0.15)), lineWidth: 0.75)
                let tick = Path(CGRect(x: -0.85, y: -30, width: 1.7, height: 5))
                for _ in 0..<12 {
                    ctx.fill(tick, with: .color(.primary.opacity(0.86)))
                    ctx.rotate(by: .degrees(30))
                }
                ctx.rotate(by: .degrees(hours * 30))
                ctx.fill(Path(roundedRect: CGRect(x: -1.6, y: -17, width: 3.2, height: 20), cornerRadius: 1.6), with: .color(.primary))
                ctx.rotate(by: .degrees(minutes * 6 - hours * 30))
                ctx.fill(Path(roundedRect: CGRect(x: -1.2, y: -23, width: 2.4, height: 28), cornerRadius: 1.2), with: .color(ink))
                ctx.fill(Path(ellipseIn: CGRect(x: -3, y: -3, width: 6, height: 6)), with: .color(ink))
            }.frame(width: 66, height: 66).padding(.vertical, 3).accessibilityHidden(true)
            Text(text(date, zone, .dateTime.hour().minute())).font(.system(size: 21, weight: .regular))
            Text(text(date, zone, .dateTime.weekday().month().day())).foregroundStyle(.secondary)
        }.lineLimit(1).minimumScaleFactor(0.75).frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            .help(text(date, zone, .dateTime.weekday(.wide).month(.wide).day().year().timeZone()))
    }
}

/// Uses the inspector's existing minute tick and its selected instant, including
/// when the selected date crosses a daylight saving transition.
private struct WorldClocks: View {
    let date: Date
    let settings: SettingsStore
    @Binding var adding: Bool
    @State private var query = ""
    @FocusState private var focused: Bool
    private var saved: [String] { settings.settings.panel.worldClocks }

    private static let cities = Set(TimeZone.knownTimeZoneIdentifiers + ["Asia/Kolkata", "Europe/Kyiv"])
        .filter { TimeZone(identifier: $0) != nil }
        .map { (id: $0, label: $0.replacingOccurrences(of: "_", with: " ")) }
        .sorted { $0.label < $1.label }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            InspectorTitle(adding ? "Add a world clock" : "World clocks")
            ForEach(saved, id: \.self) { id in
                if let zone = TimeZone(identifier: id) {
                    let name = (id.split(separator: "/").last.map(String.init) ?? id)
                        .replacingOccurrences(of: "_", with: " ")
                    HStack(spacing: 5) {
                        Text(name).lineLimit(1).truncationMode(.tail).help(id)
                        Spacer(minLength: 0)
                        Text(date, format: Date.FormatStyle(timeZone: zone).weekday().hour().minute())
                            .fixedSize()
                        RowIconButton(systemName: "minus.circle", help: "Remove " + name,
                                      label: "Remove " + name) {
                            settings.update { $0.panel.worldClocks.removeAll { $0 == id } }
                        }
                    }
                }
            }
            if adding {
                TextField("Search cities or regions", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .onAppear { query = ""; focused = true }
                let excluded = Set(saved)
                let matches = Self.cities.lazy.filter {
                    (query.isEmpty || $0.label.localizedCaseInsensitiveContains(query)) && !excluded.contains($0.id)
                }.prefix(6)
                if matches.isEmpty { Text("No matching cities").foregroundStyle(.secondary) }
                ForEach(Array(matches), id: \.id) { city in
                    Button {
                        settings.update { $0.panel.worldClocks.append(city.id) }
                        adding = false
                    } label: {
                        Text(city.label).lineLimit(1).frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }.insetTile()
    }
}

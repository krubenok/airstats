import AppKit
import SwiftUI
import AirStatKit
import Observation

enum DashboardCard: String, CaseIterable {
    case cpu = "CPU", network = "Network", memory = "Memory", disk = "Storage"
    case sensors = "Sensors", battery = "Battery", clock = "UTC"

    var modules: [PanelModule] {
        switch self {
        case .cpu: [.cpu, .processes]
        case .network: []
        case .memory: [.memory]
        case .disk: [.disk]
        case .sensors: [.thermal, .gpu]
        case .battery: [.battery]
        case .clock: []
        }
    }
}

/// Screen-space anchor. The view does not intercept clicks or key focus.
final class TileAnchor: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

struct TileMarker: NSViewRepresentable {
    let marker: TileAnchor
    func makeNSView(context: Context) -> TileAnchor { marker }
    func updateNSView(_ view: TileAnchor, context: Context) {}
}

@MainActor @Observable
final class CardInspector {
    private(set) var selected: DashboardCard?
    private var pinned = false
    @ObservationIgnored private var delay: Task<Void, Never>?
    @ObservationIgnored private var window: NSPanel?
    @ObservationIgnored private weak var engine: MetricsEngine?

    func hover(_ card: DashboardCard, anchor: TileAnchor, engine: MetricsEngine,
               settings: SettingsStore, click: Bool = false) {
        if pinned && !click { return }
        delay?.cancel()
        if click && pinned && selected == card { close(); return }
        pinned = click
        if selected == card { return }
        delay = Task { @MainActor [weak self, weak anchor] in
            if !click { try? await Task.sleep(for: .milliseconds(125)) }
            guard let self, !Task.isCancelled, let anchor, let parent = anchor.window,
                  parent.isVisible else { return }
            self.present(card, parent: parent,
                         tile: parent.convertToScreen(anchor.convert(anchor.bounds, to: nil)),
                         engine: engine, settings: settings)
        }
    }

    func stay() { delay?.cancel() }
    func leave() {
        delay?.cancel()
        guard !pinned else { return }
        delay = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled { self?.close() }
        }
    }

    func close() {
        delay?.cancel()
        pinned = false
        selected = nil
        if let window {
            window.parent?.removeChildWindow(window)
            window.orderOut(nil)
            window.contentView = nil
        }
        window = nil
        engine?.setOverviewVisible(true)
        engine = nil
    }

    static func position(parent: CGRect, tile: CGRect, screen: CGRect, size: CGSize) -> CGRect {
        let left = parent.minX - size.width
        let right = parent.maxX
        let x = left >= screen.minX || right + size.width > screen.maxX ? left : right
        return CGRect(x: max(screen.minX, min(x, screen.maxX-size.width)),
                      y: max(screen.minY, min(tile.maxY + 8, screen.maxY) - size.height),
                      width: size.width, height: size.height)
    }

    func present(_ card: DashboardCard, parent: NSWindow, tile: CGRect,
                 engine: MetricsEngine, settings: SettingsStore) {
        let wasPinned = pinned
        close()
        pinned = wasPinned
        selected = card
        self.engine = engine
        engine.setOverviewVisible(![.cpu, .memory].contains(card))
        let screen = (parent.screen?.visibleFrame ?? parent.frame).insetBy(dx: 4, dy: 4)
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.level = parent.level
        panel.title = card.rawValue + " details"
        panel.appearance = parent.appearance
        let root = CardDetail(card: card, engine: engine, settings: settings)
            .contentShape(Rectangle())
            .onHover { [weak self] inside in
                if inside { self?.stay() } else { self?.leave() }
            }
        let width: CGFloat = card == .network ? 316 : 380
        let host = ContentSizedHostingView(rootView: root.frame(width: width))
        panel.contentView = glassWindowBackdrop(around: host, cornerRadius: 18)
        let resize = { [weak parent, weak host, weak panel] in
            guard let parent, let host, let panel else { return }
            let height = min(screen.height, max(140, ceil(host.fittingSize.height)))
            let frame = Self.position(parent: parent.frame, tile: tile, screen: screen,
                                      size: CGSize(width: width, height: height))
            if frame != panel.frame { panel.setFrame(frame, display: true) }
        }
        host.onContentSizeChange = { DispatchQueue.main.async { resize() } }
        resize()
        parent.addChildWindow(panel, ordered: .above)
        self.window = panel
        panel.orderFront(nil)
    }
}

struct DashboardTile<Content: View>: View {
    let card: DashboardCard
    let inspector: CardInspector
    let engine: MetricsEngine
    let settings: SettingsStore
    @ViewBuilder let content: () -> Content
    @State private var anchor = TileAnchor()
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let active = inspector.selected == card
        Button {
            inspector.hover(card, anchor: anchor, engine: engine, settings: settings, click: true)
        } label: {
            content().frame(maxWidth: .infinity)
                .padding(.horizontal, 9).padding(.vertical, 8)
                .background(.primary.opacity(0.045), in: shape)
                .overlay(shape.strokeBorder(active ? Color.accentColor : .primary.opacity(0.09),
                                            lineWidth: active ? 1.25 : 0.75))
                .background(TileMarker(marker: anchor))
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { inspector.hover(card, anchor: anchor, engine: engine, settings: settings) }
            else { inspector.leave() }
        }
        .accessibilityHint("Show \(card.rawValue) details")
    }
}

struct CardDetail: View {
    let card: DashboardCard
    let engine: MetricsEngine
    let settings: SettingsStore
    private static func utcDate(_ date: Date) -> String {
        var style = Date.FormatStyle.dateTime.weekday(.wide).month(.wide).day().year()
        style.timeZone = TimeZone(secondsFromGMT: 0)!
        return style.format(date)
    }
    private let expanded: PanelLayoutState = {
        let state = PanelLayoutState()
        state.collapsedModulesOverride = []
        return state
    }()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                if card == .network {
                    NetworkInspector(engine: engine, settings: settings)
                } else if card == .clock {
                    TimelineView(.everyMinute) { tick in
                        Text("Coordinated Universal Time").bold()
                        Text(Self.utcDate(tick.date))
                        HStack { Text("Local"); Spacer(); Text("UTC") }.foregroundStyle(.secondary)
                        Divider()
                        ForEach(-3...3, id: \.self) { hour in
                            let date = tick.date.addingTimeInterval(3600 * Double(hour))
                            HStack {
                                Text(date, format: .dateTime.hour().minute())
                                Spacer()
                                Text(CombinedOverview.utc(date, weekday: true))
                            }.foregroundStyle(hour == 0 ? Color.accentColor : .primary)
                        }
                    }
                } else {
                    ForEach(card.modules, id: \.self) { module in
                        Label(module.label, systemImage: module.symbolName).font(.headline)
                        PanelModuleView(module: module, engine: engine, settings: settings,
                                        layout: expanded, captionColumnWidth: 0).detail
                    }
                    if card == .sensors, let t = engine.thermal.value {
                        ForEach(t.sensors, id: \.id) { s in
                            LabeledContent(s.name, value: MetricFormatter(settings: settings.settings.general).temperature(s.celsius))
                        }
                    }
                }
            }.padding(card == .network ? 9 : 16)
        }
        .scrollBounceBehavior(.basedOnSize)
        .environment(\.metricFormatter, MetricFormatter(settings: settings.settings.general))
        .monospacedDigit()
    }
}

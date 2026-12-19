import AppKit
import SwiftUI
import AirStatKit
import Observation

enum DashboardCard: String, CaseIterable {
    case cpu = "CPU", network = "Network", memory = "Memory", disk = "Storage"
    case sensors = "Sensors", battery = "Battery", clock = "UTC"

    var width: CGFloat {
        switch self {
        case .network, .clock: 316
        case .sensors: 332
        default: 360
        }
    }

    var modules: [PanelModule] {
        switch self {
        case .cpu: [.cpu, .processes]
        case .network: []
        case .memory: [.memory]
        case .disk: [.disk]
        case .sensors: []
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

/// Hover only orders the panel front. Keyboard activation explicitly enters it.
final class InspectorPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func enterFromKeyboard() {
        makeKey()
        recalculateKeyViewLoop()
        selectNextKeyView(nil)
    }
}

@MainActor @Observable
final class CardInspector {
    private(set) var selected: DashboardCard?
    private var pinned = false
    private let meter = NetworkProcessMeter()
    @ObservationIgnored private var delay: Task<Void, Never>?
    @ObservationIgnored private var window: InspectorPanel?
    @ObservationIgnored private weak var engine: MetricsEngine?

    func hover(_ card: DashboardCard, anchor: TileAnchor, engine: MetricsEngine,
               settings: SettingsStore, click: Bool = false, keyboard: Bool = false) {
        if pinned && !click { return }
        delay?.cancel()
        if click && pinned && selected == card { close(); return }
        pinned = click
        if selected == card {
            if keyboard { window?.enterFromKeyboard() }
            return
        }
        delay = Task { @MainActor [weak self, weak anchor] in
            if !click { try? await Task.sleep(for: .milliseconds(125)) }
            guard let self, !Task.isCancelled, let anchor, let parent = anchor.window,
                  parent.isVisible else { return }
            self.present(card, parent: parent,
                         tile: parent.convertToScreen(anchor.convert(anchor.bounds, to: nil)),
                         engine: engine, settings: settings)
            if keyboard { self.window?.enterFromKeyboard() }
        }
    }

    func stay() { delay?.cancel() }
    func leave() {
        guard !pinned else { return }
        delay?.cancel()
        delay = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled { self?.close() }
        }
    }

    func close() { dismiss(keepingProcesses: false) }

    private func dismiss(keepingProcesses: Bool) {
        delay?.cancel()
        pinned = false
        selected = nil
        if let window {
            let parent = window.parent
            window.delegate = nil
            if window.isKeyWindow, parent?.isVisible == true { parent?.makeKey() }
            parent?.removeChildWindow(window)
            window.orderOut(nil)
            window.contentView = nil
        }
        window = nil
        if !keepingProcesses { engine?.setOverviewVisible(true) }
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
        // The two inspectors use the same counters. Preserve the live sample
        // and any pending second read when moving directly between them.
        let showsProcesses = card == .cpu || card == .memory
        dismiss(keepingProcesses: showsProcesses && self.engine === engine)
        pinned = wasPinned
        selected = card
        self.engine = engine
        engine.setOverviewVisible(!showsProcesses)
        let screen = (parent.screen?.visibleFrame ?? parent.frame).insetBy(dx: 4, dy: 4)
        let panel = InspectorPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.delegate = parent.delegate as? PanelController
        panel.becomesKeyOnlyIfNeeded = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.level = parent.level
        panel.title = card.rawValue + " details"
        panel.appearance = parent.appearance
        let root = CardDetail(card: card, engine: engine, settings: settings, meter: meter)
            .contentShape(Rectangle())
            .onHover { [weak self] inside in
                if inside { self?.stay() } else { self?.leave() }
            }
        let width = card.width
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
            let event = NSApp.currentEvent?.type
            inspector.hover(card, anchor: anchor, engine: engine, settings: settings, click: true,
                            keyboard: event == .keyDown || event == .keyUp)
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
        .accessibilityHint("Pin or unpin \(card.rawValue) details")
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

struct CardDetail: View {
    let card: DashboardCard
    let engine: MetricsEngine
    let settings: SettingsStore
    var preview = false
    var meter = NetworkProcessMeter()
    private let expanded: PanelLayoutState = {
        let state = PanelLayoutState()
        state.collapsedModulesOverride = []
        return state
    }()

    var body: some View {
        ScrollView { contents }
            .scrollBounceBehavior(.basedOnSize)
    }

    var contents: some View {
        VStack(alignment: .leading, spacing: 7) {
            switch card {
            case .network:
                NetworkInspector(engine: engine, settings: settings, meter: meter)
            case .sensors:
                SensorInspector(engine: engine, settings: settings)
            case .clock:
                if preview {
                    ClockInspector(now: Date(timeIntervalSince1970: 1_797_578_100), settings: settings)
                } else {
                    TimelineView(.everyMinute) { tick in ClockInspector(now: tick.date, settings: settings) }
                }
            default:
                ForEach(card.modules, id: \.self) { module in
                    VStack(alignment: .leading, spacing: 7) {
                        InspectorTitle(module.label)
                        PanelModuleView(module: module, engine: engine, settings: settings,
                                        layout: expanded, captionColumnWidth: 0, inspectorTint: InstrumentInk.blue)
                    }.padding(.vertical, 3).insetTile()
                }
            }
        }.padding(9)
        .environment(\.metricFormatter, MetricFormatter(settings: settings.settings.general))
        .monospacedDigit()
    }
}

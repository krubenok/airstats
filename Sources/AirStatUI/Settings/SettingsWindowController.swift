import AppKit
import SwiftUI
import AirStatKit

/// Accessory apps have no Edit menu to dispatch shortcuts. Let the focused
/// AppKit editor handle its own selection, pasteboard and undo history.
@MainActor
final class SettingsWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard let editor = firstResponder as? NSTextView,
              let key = event.charactersIgnoringModifiers?.lowercased() else {
            return super.performKeyEquivalent(with: event)
        }
        let modifiers = event.modifierFlags.intersection([.command, .shift, .control, .option])
        switch (modifiers, key) {
        case (.command, "v") where editor.isEditable: editor.paste(nil)
        case (.command, "x") where editor.isEditable: editor.cut(nil)
        case (.command, "c"): editor.copy(nil)
        case (.command, "a"): editor.selectAll(nil)
        case (.command, "z") where editor.isEditable: editor.undoManager?.undo()
        case ([.command, .shift], "z") where editor.isEditable: editor.undoManager?.redo()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}

/// Standard document-less preferences window.
@MainActor
public final class SettingsWindowController: NSObject, NSWindowDelegate {

    private let engine: MetricsEngine
    private let settings: SettingsStore
    /// Shared with the threshold monitor, so the notifications pane reports the same
    /// grant the alerts actually depend on rather than a second opinion.
    private let authority: NotificationAuthority?
    private var window: NSWindow?
    private static let paneKey = "AirStats.lastSettingsPane"

    static func restoredPane(in defaults: UserDefaults) -> SettingsTab {
        defaults.string(forKey: paneKey).flatMap(SettingsTab.init(rawValue:)) ?? .general
    }

    public init(engine: MetricsEngine, settings: SettingsStore,
                authority: NotificationAuthority? = nil) {
        self.engine = engine
        self.settings = settings
        self.authority = authority
        super.init()
    }

    public func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        // Two preferences are process state rather than stored values, so they take
        // effect only when something applies them. Doing it here means opening
        // settings always reconciles the app with what the user asked for, whatever
        // happened at launch.
        Self.applyProcessPreferences(settings.settings)
        // A menu bar app is an accessory; it must activate explicitly or the
        // settings window opens behind whatever the user was doing.
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.standardWindowButton(.zoomButton)?.isEnabled = false
        window.toolbar?.allowsUserCustomization = false
    }

    /// Panes of forms, chart galleries and colour wells cost 12.6 MB of dirty,
    /// non-reclaimable heap (`footprint`, MALLOC_SMALL, this machine) once they have
    /// been built. Settings is opened rarely and closed for the rest of the session, so
    /// keeping that resident until quit is the worst of both worlds — the window is
    /// discarded on close and rebuilt on the next `show`.
    public func windowWillClose(_ notification: Notification) {
        window = nil
    }

    private func makeWindow() -> NSWindow {
        let window = SettingsWindow()
        let root = SettingsRootView(settings: settings, engine: engine,
                                    authority: authority, initialTab: Self.restoredPane(in: .standard)) { [weak window] tab in
            UserDefaults.standard.set(tab.rawValue, forKey: SettingsWindowController.paneKey)
            window?.title = tab.label
        }
        window.delegate = self
        window.title = "AirStats Settings"
        window.styleMask = [.titled, .closable, .resizable, .fullSizeContentView]
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .unified
        window.contentViewController = NSHostingController(rootView: root)
        window.contentMinSize = SettingsRootView.minimumSize
        window.setContentSize(SettingsRootView.windowSize)
        window.center()
        window.setFrameAutosaveName("AirStatsSettingsWindow")
        return window
    }

    public static func applyProcessPreferences(_ settings: AirStatKit.Settings) {
        switch settings.general.appearance {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
        let policy: NSApplication.ActivationPolicy = settings.general.showsDockIcon ? .regular : .accessory
        if NSApp.activationPolicy() != policy {
            NSApp.setActivationPolicy(policy)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    /// Imports, reloads and resets must apply the same live effects as edits.
    static func applyLoadedSettings(_ store: SettingsStore) -> String? {
        applyProcessPreferences(store.settings)
        let requested = store.settings.general.launchAtLogin
        if let error = LoginItem.synchronize(enabled: requested) {
            store.update { $0.general.launchAtLogin = LoginItem.isEnabled }
            return "Couldn’t update Open at Login. " + error.localizedDescription
        }
        return nil
    }
}

/// The settings window's content: a source list of panes beside the selected one,
/// which is the shape macOS System Settings uses.
struct SettingsRootView: View {
    let settings: SettingsStore
    let engine: MetricsEngine?
    /// Nil for the same reason: `UNUserNotificationCenter` traps outside an app bundle.
    let authority: NotificationAuthority?
    /// Lets the window title follow the selected pane, which is what System
    /// Settings does and what `navigationTitle` used to give us for free.
    var onPaneChange: ((SettingsTab) -> Void)?

    @State private var remoteDraft = ""
    @State private var tab: SettingsTab

    static let windowSize = NSSize(width: 820, height: 630)
    static let minimumSize = NSSize(width: 760, height: 460)

    init(settings: SettingsStore, engine: MetricsEngine? = nil,
         authority: NotificationAuthority? = nil,
         initialTab: SettingsTab? = nil, onPaneChange: ((SettingsTab) -> Void)? = nil) {
        self.settings = settings
        self.engine = engine
        self.authority = authority
        self.onPaneChange = onPaneChange
        _tab = State(initialValue: initialTab ?? SettingsTab.renderDefault)
    }

    var body: some View {
        NavigationSplitView {
            List(selection: Binding<SettingsTab?>(
                get: { tab }, set: { if let selected = $0 { tab = selected } }
            )) {
                Section {
                    destination(.general)
                    destination(.appearance)
                }
                Section("Monitoring") {
                    destination(.menuBar)
                    destination(.desktopWidget)
                    destination(.notifications)
                    destination(.remote)
                }
                Section {
                    destination(.shortcuts)
                    destination(.about)
                }
            }
            .listStyle(.sidebar)
            .accessibilityLabel("Settings sections")
            .navigationSplitViewColumnWidth(min: 182, ideal: 200, max: 215)
            .navigationTitle("AirStats")
        } detail: {
            pane
                .id(tab)
                .frame(minWidth: 540, maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle(tab.label)
                .toolbar {
                    if !tab.sections.isEmpty {
                        ToolbarItem(placement: .primaryAction) {
                            RestoreDefaultsButton(settings: settings, sections: tab.sections, title: tab.label)
                                .id(tab)
                        }
                    }
                }
        }
        .frame(minWidth: Self.minimumSize.width, minHeight: Self.minimumSize.height)
        .onAppear { onPaneChange?(tab) }
        .onChange(of: tab) { _, newValue in onPaneChange?(newValue) }
    }

    private func destination(_ item: SettingsTab) -> some View {
        Label {
            Text(item.label).padding(.leading, 5)
        } icon: {
            Image(systemName: item.symbolName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(item.tint.gradient, in: RoundedRectangle(cornerRadius: 6))
        }
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .tag(item)
    }

    @ViewBuilder
    private var pane: some View {
        switch tab {
        case .remote: RemotePane(settings: settings, input: $remoteDraft)
        case .general: GeneralPane(settings: settings)
        case .menuBar: MenuBarPane(settings: settings, engine: engine)
        case .appearance: AppearancePane(settings: settings)
        case .desktopWidget: DesktopWidgetPane(settings: settings, engine: engine)
        case .notifications: NotificationsPane(settings: settings, engine: engine,
                                               authority: authority)
        case .shortcuts: ShortcutsPane(settings: settings)
        case .about: AboutPane(settings: settings, engine: engine)
        }
    }
}

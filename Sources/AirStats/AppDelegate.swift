import AppKit
import AirStatKit
import AirStatUI

/// Thin lifecycle shell. All real wiring lives in `AppCoordinator` so it can be
/// constructed in tests without an `NSApplication`.
final class AppDelegate: NSObject, NSApplicationDelegate {

    private var coordinator: AppCoordinator?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMenus()
        let coordinator = AppCoordinator()
        self.coordinator = coordinator
        coordinator.start()
    }

    // A status item's context menu only handles shortcuts while it is open.
    // Route normal app commands through the active window and responder chain.
    private func installMenus() {
        let main = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let menu = NSMenu(title: title)
            let item = NSMenuItem()
            main.addItem(item)
            item.submenu = menu
            return menu
        }
        let app = submenu("AirStats")
        app.addItem(withTitle: "Settings…", action: #selector(showPreferences), keyEquivalent: ",").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Hide AirStats", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
            .keyEquivalentModifierMask = [.option, .command]
        app.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Quit AirStats", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = submenu("Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Paste and Match Style", action: #selector(NSTextView.pasteAsPlainText(_:)), keyEquivalent: "v")
            .keyEquivalentModifierMask = [.option, .shift, .command]
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let window = submenu("Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.windowsMenu = window
        NSApp.mainMenu = main
    }

    @MainActor @objc private func showPreferences() { coordinator?.showSettings() }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator?.shutdown()
    }

    /// The app has no windows in the ordinary sense; never quit because the panel closed.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Launching an already-running copy from Spotlight, the Finder or `open`.
    ///
    /// A menu bar app has nothing to raise, so the default behaviour is to do nothing,
    /// and nothing is exactly what a "did that work?" second launch looks like. Settings
    /// is the only window the app owns, so that is what opening it means.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        coordinator?.showSettings()
        return true
    }
}

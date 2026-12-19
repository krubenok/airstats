import SwiftUI
import AppKit
import AirStatKit

/// Renders a stored key combination the way macOS writes them in menus.
///
/// Modifiers appear in Apple's canonical order (⌃⌥⇧⌘) regardless of the order the
/// user happened to press them, so two recordings of the same chord always read
/// identically.
enum ShortcutDisplay {

    static func string(for shortcut: AirStatKit.KeyboardShortcut) -> String {
        modifierGlyphs(shortcut.modifierFlags) + keyName(for: shortcut)
    }

    static func modifierGlyphs(_ rawFlags: UInt) -> String {
        let flags = NSEvent.ModifierFlags(rawValue: rawFlags)
        var glyphs = ""
        if flags.contains(.control) { glyphs += "⌃" }
        if flags.contains(.option) { glyphs += "⌥" }
        if flags.contains(.shift) { glyphs += "⇧" }
        if flags.contains(.command) { glyphs += "⌘" }
        return glyphs
    }

    /// Spoken form for VoiceOver — the glyphs alone are announced as unrelated
    /// symbols, which makes a recorded shortcut unverifiable without sight.
    static func accessibleString(for shortcut: AirStatKit.KeyboardShortcut) -> String {
        let flags = NSEvent.ModifierFlags(rawValue: shortcut.modifierFlags)
        var parts: [String] = []
        if flags.contains(.control) { parts.append("Control") }
        if flags.contains(.option) { parts.append("Option") }
        if flags.contains(.shift) { parts.append("Shift") }
        if flags.contains(.command) { parts.append("Command") }
        parts.append(keyName(for: shortcut))
        return parts.joined(separator: " ")
    }

    /// Named keys come from the key code, which is layout-independent. Everything
    /// else falls back to the characters recorded at capture time.
    static func keyName(for shortcut: AirStatKit.KeyboardShortcut) -> String {
        if let named = namedKeys[shortcut.keyCode] { return named }
        let characters = shortcut.characters.trimmingCharacters(in: .whitespacesAndNewlines)
        if characters.isEmpty { return "Key \(shortcut.keyCode)" }
        return characters.uppercased()
    }

    /// Virtual key codes for keys with no printable character. Values are the
    /// stable `kVK_` constants from Carbon's Events.h.
    private static let namedKeys: [UInt16: String] = [
        36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 53: "⎋", 76: "⌤", 117: "⌦",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
        115: "↖", 116: "⇞", 119: "↘", 121: "⇟",
        123: "←", 124: "→", 125: "↓", 126: "↑",
    ]
}

/// One monitor per pane. Release Carbon registrations during capture so a
/// previously assigned chord reaches the recorder instead of firing its action.
@MainActor @Observable
final class ShortcutCapture {
    private(set) var action: ShortcutAction?
    var rejection: String?
    @ObservationIgnored private var monitor: Any?

    func begin(_ action: ShortcutAction, handle: @escaping @MainActor (NSEvent) -> Void) {
        cancel()
        self.action = action
        GlobalHotKeyCenter.active?.setRecording(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let consumed = MainActor.assumeIsolated {
                guard let self, self.action == action else { return false }
                if event.keyCode == 48 {
                    self.cancel()
                    return false
                }
                handle(event)
                return true
            }
            return consumed ? nil : event
        }
    }

    func cancel() {
        guard action != nil else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        action = nil
        rejection = nil
        GlobalHotKeyCenter.active?.setRecording(false)
    }

    static func conflict(_ key: AirStatKit.KeyboardShortcut, for action: ShortcutAction,
                         in bindings: [ShortcutAction: AirStatKit.KeyboardShortcut]) -> String? {
        if let other = bindings.first(where: {
            $0.key != action && $0.value.keyCode == key.keyCode
                && $0.value.carbonModifierFlags == key.carbonModifierFlags
        }) {
            return "Already assigned to \(other.key.label)."
        }
        let flags = NSEvent.ModifierFlags(rawValue: key.modifierFlags)
        let character = key.characters.lowercased()
        if (flags == .command && ["a", "c", "v", "x", "z", ",", "w", "h", "q"].contains(character))
            || (flags == [.command, .shift] && character == "z") {
            return "Choose a different shortcut. macOS uses this one."
        }
        return nil
    }
}

struct ShortcutRecorderField: View {
    let action: ShortcutAction
    let settings: SettingsStore

    let capture: ShortcutCapture
    private var isRecording: Bool { capture.action == action }

    private var shortcut: AirStatKit.KeyboardShortcut? {
        settings.settings.shortcuts.bindings[action]
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: Design.Space.xs) {
            HStack(spacing: Design.Space.m) {
                Button(action: toggleRecording) {
                    Text(fieldTitle)
                        .font(.body.monospacedDigit())
                        .frame(minWidth: 96)
                }
                .accessibilityLabel("\(action.label) shortcut")
                .accessibilityValue(accessibleValue)
                .accessibilityHint(isRecording
                    ? "Press the key combination to assign, or press Escape to cancel"
                    : "Activate, then press a key combination")
                .help(isRecording ? "Press a key combination. Escape cancels." : "Click to record a shortcut")

                Button {
                    clear()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(Design.Palette.tertiaryText)
                .disabled(shortcut == nil)
                .help("Remove this shortcut")
                .accessibilityLabel("Remove the \(action.label) shortcut")
            }
            if isRecording, let rejection = capture.rejection {
                Text(rejection)
                    .font(.caption)
                    .foregroundStyle(Color(nsColor: .systemOrange))
            }
        }
    }

    private var fieldTitle: String {
        if isRecording { return "Recording…" }
        guard let shortcut else { return "Record Shortcut" }
        return ShortcutDisplay.string(for: shortcut)
    }

    private var accessibleValue: String {
        if isRecording { return "Recording" }
        guard let shortcut else { return "None" }
        return ShortcutDisplay.accessibleString(for: shortcut)
    }

    // MARK: Recording

    private func toggleRecording() {
        if isRecording { capture.cancel() } else { capture.begin(action, handle: handle) }
    }

    private func handle(_ event: NSEvent) {
        // Escape with no modifiers is how the user backs out; recording ⎋ itself
        // would leave no way to abandon a mis-press.
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if event.keyCode == 53 && flags.isEmpty {
            capture.cancel()
            return
        }
        if event.keyCode == 51 && flags.isEmpty {
            clear()
            return
        }

        let significant: NSEvent.ModifierFlags = [.command, .control, .option]
        guard !flags.intersection(significant).isEmpty else {
            // A bare key, or Shift plus a key, would fire while the user is typing
            // anywhere on the system.
            capture.rejection = "Include ⌘, ⌃ or ⌥."
            return
        }

        let recorded = AirStatKit.KeyboardShortcut(keyCode: event.keyCode,
                                                  modifierFlags: flags.rawValue,
                                                  characters: event.charactersIgnoringModifiers ?? "")
        if let conflict = ShortcutCapture.conflict(recorded, for: action, in: settings.settings.shortcuts.bindings) {
            capture.rejection = conflict
            return
        }
        settings.update { $0.shortcuts.bindings[action] = recorded }
        capture.cancel()
    }

    private func clear() {
        capture.cancel()
        settings.update { $0.shortcuts.bindings[action] = nil }
    }
}

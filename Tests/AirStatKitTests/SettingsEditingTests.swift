import AppKit
import SwiftUI
import Testing
import AirStatKit
@testable import AirStatUI

@MainActor
struct SettingsEditingTests {
    // Exercise actual keyboard dispatch without reading or replacing the user's clipboard.
    private final class Editor: NSTextView {
        override func paste(_ sender: Any?) { insertText("mac.example.ts.net", replacementRange: selectedRange()) }
    }

    @Test func keyboardEditing() throws {
        _ = NSApplication.shared
        let window = SettingsWindow()
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let editor = Editor(frame: NSRect(x: 0, y: 0, width: 300, height: 30))
        editor.isFieldEditor = true
        editor.string = "old"
        window.contentView = editor
        try #require(window.makeFirstResponder(editor))
        func press(_ key: String, _ code: UInt16) throws -> Bool {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: key, charactersIgnoringModifiers: key,
                isARepeat: false, keyCode: code))
            return window.performKeyEquivalent(with: event)
        }
        #expect(try press("a", 0))
        #expect(try press("v", 9))
        #expect(editor.string == "mac.example.ts.net")
    }

    @Test func remoteAddressSubmission() throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = SettingsStore(directory: directory)
        let window = SettingsWindow()
        window.isReleasedWhenClosed = false
        defer {
            window.close()
            store.flush()
            try? FileManager.default.removeItem(at: directory)
        }
        var draft = ""
        let view = NSHostingView(rootView: RemotePane(settings: store, input: Binding(
            get: { draft }, set: { draft = $0 }
        )))
        window.contentView = view
        window.setContentSize(NSSize(width: 580, height: 630))
        view.layoutSubtreeIfNeeded()
        func addressField(_ view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable { return field }
            return view.subviews.lazy.compactMap(addressField).first
        }
        let field = try #require(addressField(view))
        try #require(window.makeFirstResponder(field))
        field.selectText(nil)
        let editor = try #require(field.currentEditor() as? NSTextView)
        // Use the actual SwiftUI field editor without touching the general pasteboard.
        editor.insertText("https://mac.example.ts.net:9474/", replacementRange: editor.selectedRange())
        #expect(draft == "https://mac.example.ts.net:9474/")
        editor.insertNewline(nil)
        #expect(store.settings.remoteHosts == ["mac.example.ts.net"])
        #expect(draft.isEmpty)
    }

    @Test func addresses() {
        for text in [" Mac.Example.ts.net.\n", "https://mac.example.ts.net:9474/",
                     "mac.example.ts.net:9474", "https://mac.example.ts.net:9474/v1/stats"] {
            #expect(RemoteHost.fromAddress(text) == "mac.example.ts.net")
        }
        for text in ["http://mac.example.ts.net", "https://mac.example.ts.net:443/",
                     "https://name@mac.example.ts.net/", "https://mac.example.ts.net/path",
                     "mac.example.ts.net?foo", "https://mac.example.ts.net.evil/"] {
            #expect(RemoteHost.fromAddress(text) == nil)
        }
    }
}

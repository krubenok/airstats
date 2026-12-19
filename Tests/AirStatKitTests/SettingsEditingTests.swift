import AppKit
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

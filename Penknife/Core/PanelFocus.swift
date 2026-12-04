import AppKit
import SwiftUI

/// Tab between a panel's search field and its list (CB-38, MAC-89; user 2026-12-04: "si busco en
/// la barra y quiero seleccionar el macro con tab, no puedo … no es accesible"). Shared by the
/// clipboard panel and the ⌃⌥M list: both keep their keys in `sendEvent`, so this decides first.
enum PanelFocus {
    enum Action: Equatable {
        /// Tab or ⇧Tab: search field ↔ list.
        case toggle
        /// A typed character while the list has the keyboard: back to the search, with it.
        case type(String)
        /// Delete while the list has the keyboard: back to the search, one character less.
        case backspace
    }

    static func action(keyCode: Int, characters: String?, flags: NSEvent.ModifierFlags, listFocused: Bool) -> Action? {
        let flags = flags.intersection([.command, .option, .control, .shift])
        guard flags.isSubset(of: [.shift]) else { return nil }
        if keyCode == 48 { return .toggle }
        guard listFocused else { return nil }
        if keyCode == 51 { return .backspace }
        // Printable only: Return, Esc and the arrows (U+F700…) stay the list's.
        guard let characters, !characters.isEmpty,
              characters.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && !(0xF700...0xF8FF).contains($0.value) })
        else { return nil }
        return .type(characters)
    }
}

/// The keyboard focus ring around the highlighted row while the list has the keyboard, so it's
/// clear Tab moved there (the search field's caret is gone then).
struct ListFocusRing: ViewModifier {
    let shown: Bool

    func body(content: Content) -> some View {
        content.overlay {
            if shown {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 3)
                    .padding(-3)
                    .accessibilityHidden(true)
            }
        }
        .zIndex(shown ? 1 : 0)
    }
}

extension NSWindow {
    /// Gives the keyboard back to the panel's search field with the caret at the end, so a key
    /// typed in the list adds to the search instead of replacing it (GN-32).
    func focusSearchField() {
        guard let field = contentView.flatMap(Self.searchField) else { return }
        if (firstResponder as? NSText)?.delegate as? NSTextField !== field { makeFirstResponder(field) }
        if let editor = field.currentEditor() {
            editor.selectedRange = NSRange(location: (editor.string as NSString).length, length: 0)
        }
    }

    /// The first editable text field: the search field at the top of the panels.
    private static func searchField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable { return field }
        for subview in view.subviews { if let field = searchField(in: subview) { return field } }
        return nil
    }
}

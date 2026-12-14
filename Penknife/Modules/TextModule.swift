import AppKit
import ApplicationServices
import Carbon.HIToolbox
import KeyboardShortcuts

/// One change the Text module makes to the selected text (R-44, TXT rules). Pure: tests call
/// `apply` directly.
enum TextChange: String, CaseIterable {
    case uppercase, lowercase, capitalize, sentence, spaces, invert

    /// Each title is written in its own style (copywriter, 2026-12-14).
    var title: String {
        switch self {
        case .uppercase: String(localized: "UPPERCASE")
        case .lowercase: String(localized: "lowercase")
        case .capitalize: String(localized: "Capitalize Each Word")
        case .sentence: String(localized: "Sentence case")
        case .spaces: String(localized: "Clean Up Spaces")
        case .invert: String(localized: "Invert Case")
        }
    }

    var symbol: String {
        switch self {
        case .uppercase: "textformat.size.larger"
        case .lowercase: "textformat.size.smaller"
        case .capitalize: "textformat.abc"
        case .sentence: "text.alignleft"
        case .spaces: "text.justify.left"
        case .invert: "arrow.up.arrow.down"
        }
    }

    var shortcut: KeyboardShortcuts.Name {
        switch self {
        case .uppercase: .textUppercase
        case .lowercase: .textLowercase
        case .capitalize: .textCapitalize
        case .sentence: .textSentence
        case .spaces: .textSpaces
        case .invert: .textInvert
        }
    }

    func apply(to text: String, locale: Locale = .current) -> String {
        switch self {
        case .uppercase: text.uppercased(with: locale)
        case .lowercase: text.lowercased(with: locale)
        case .capitalize: Self.capitalizeWords(text, locale: locale)
        case .sentence: Self.sentenceCase(text, locale: locale)
        case .spaces: Self.cleanSpaces(text)
        case .invert: Self.invertCase(text, locale: locale)
        }
    }

    /// TXT-03: the first letter of every word in capitals, the rest in small letters. An
    /// apostrophe inside a word keeps it one word ("Don't", "L'amour").
    static func capitalizeWords(_ text: String, locale: Locale) -> String {
        var result = ""
        var inWord = false
        for character in text {
            if character.isLetter || character.isNumber || (inWord && (character == "'" || character == "’")) {
                result += inWord ? String(character).lowercased(with: locale) : String(character).uppercased(with: locale)
                inWord = true
            } else {
                result.append(character)
                inWord = false
            }
        }
        return result
    }

    /// TXT-04: small letters, except the first letter of the text, of each line, and after . ! ? …
    /// followed by a space. Opening marks (¿ ¡ « ( ") don't count as the first letter.
    static func sentenceCase(_ text: String, locale: Locale) -> String {
        var result = ""
        var capitalizeNext = true
        var afterEnd = false
        for character in text {
            if character.isLetter {
                result += capitalizeNext ? String(character).uppercased(with: locale) : String(character).lowercased(with: locale)
                capitalizeNext = false
                afterEnd = false
                continue
            }
            result.append(character)
            if character.isNumber {
                capitalizeNext = false
                afterEnd = false
            } else if ".!?…".contains(character) {
                afterEnd = true
            } else if character.isNewline {
                capitalizeNext = true
                afterEnd = false
            } else if character.isWhitespace {
                if afterEnd { capitalizeNext = true }
                afterEnd = false
            } else if !(afterEnd && "\"'”’»)]".contains(character)) {
                afterEnd = false
            }
        }
        return result
    }

    /// TXT-06: capitals become small letters and small letters capitals ("hOLA" → "Hola").
    static func invertCase(_ text: String, locale: Locale) -> String {
        var result = ""
        for character in text {
            if character.isUppercase {
                result += String(character).lowercased(with: locale)
            } else if character.isLowercase {
                result += String(character).uppercased(with: locale)
            } else {
                result.append(character)
            }
        }
        return result
    }

    /// TXT-05: spaces and tabs in a row become one space and line ends are trimmed; a line that
    /// doesn't end a sentence joins the next one (text copied from a PDF), and a word cut with a
    /// hyphen at the line end is put back together. Blank lines between paragraphs stay (one);
    /// list items (-, •, *, 1.) stay on their own line.
    static func cleanSpaces(_ text: String) -> String {
        let unified = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = unified.split(separator: "\n", omittingEmptySubsequences: false).map(collapse)
        var paragraphs: [String] = []
        var current: String?
        for line in lines {
            if line.isEmpty {
                if let current { paragraphs.append(current) }
                current = nil
                continue
            }
            guard let previous = current else {
                current = line
                continue
            }
            if !joins(previous, line) {
                current = previous + "\n" + line
            } else if previous.hasSuffix("-"), previous.dropLast().last?.isLetter == true, line.first?.isLowercase == true {
                current = String(previous.dropLast()) + line
            } else {
                current = previous + " " + line
            }
        }
        if let current { paragraphs.append(current) }
        let result = paragraphs.joined(separator: "\n\n")
        return unified.hasSuffix("\n") && !result.isEmpty ? result + "\n" : result
    }

    private static func collapse(_ line: Substring) -> String {
        var result = ""
        var pendingSpace = false
        for character in line {
            if character.isWhitespace {
                pendingSpace = !result.isEmpty
            } else {
                if pendingSpace { result.append(" ") }
                result.append(character)
                pendingSpace = false
            }
        }
        return result
    }

    private static func joins(_ previous: String, _ next: String) -> Bool {
        let end = previous.reversed().first { !"\"'”’»)]".contains($0) }
        if let end, ".!?…:;".contains(end) { return false }
        if let first = next.first, "-•*–—·▪◦".contains(first) { return false }
        let digits = next.prefix { $0.isNumber }
        if !digits.isEmpty, let mark = next.dropFirst(digits.count).first, mark == "." || mark == ")" { return false }
        return true
    }
}

/// Text (R-44): changes the selected text in the app in front, from a shortcut or the menu.
/// Nothing runs and nothing is watched until a shortcut is pressed. The selection is read and
/// replaced through Accessibility when the app allows it (the clipboard is not touched);
/// otherwise ⌘C, change, ⌘V, and the user's clipboard comes back whole.
final class TextModule: Module {
    let id = ModuleID.text
    var needsAccessibility: Bool { true }

    /// Clipboard History doesn't keep the copy and paste the fallback makes (TXT-11).
    weak var clipboard: ClipboardModule?
    private var task: Task<Void, Never>?

    var actions: [ModuleAction] {
        TextChange.allCases.map { change in
            ModuleAction(shortcut: change.shortcut, title: change.title, symbol: change.symbol,
                         group: (id.title, id.symbol),
                         perform: { [weak self] in self?.run(change) })
        }
    }

    func start() {}

    func stop() {}

    func run(_ change: TextChange) {
        // One change at a time; never while a macro types.
        guard task == nil, !MacroRunner.shared.isBusy else { return }
        guard Permissions.shared.ensureAccessibility() else {
            HUD.shared.showPermissionNeeded(.text)
            return
        }
        task = Task { @MainActor [weak self] in
            await self?.perform(change)
            self?.task = nil
        }
    }

    private enum Failure { case noSelection, password, terminal }

    /// TXT-15: in a terminal a selection is output, not something to edit, and a paste goes to
    /// the command line, where a line break runs it (QA 2026-12-14: a changed `touch` ran).
    static let terminals: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "dev.warp.Warp",
        "net.kovidgoyal.kitty", "org.alacritty", "io.alacritty", "com.mitchellh.ghostty", "co.zeit.hyper",
        "com.github.wez.wezterm", "org.tabby", "com.raphaelamorim.rio",
    ]

    private func perform(_ change: TextChange) async {
        if let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier, Self.terminals.contains(app) {
            return notChanged(.terminal)
        }
        let focused = Selection.focusedElement()
        if let focused {
            if Selection.isSecure(focused) { return notChanged(.password) }
            switch await Selection.replace(in: focused, with: change) {
            case .done: return announce(change)
            case .alreadyDone: return announce(change, changed: false)
            case .empty: return notChanged(.noSelection)
            case .unsupported: break
            }
        }
        // Secure Event Input on: synthetic ⌘C and ⌘V don't arrive (same check as macros).
        guard !IsSecureEventInputEnabled() else { return notChanged(.password) }
        await viaClipboard(change)
    }

    /// TXT-10: ⌘C, change, paste marked temporary, then the user's clipboard comes back whole
    /// (every item and type) unless they copied something meanwhile.
    private func viaClipboard(_ change: TextChange) async {
        await EventPoster.waitForModifiersUp()
        let pasteboard = NSPasteboard.general
        clipboard?.suspendCapture()
        defer { clipboard?.resumeCapture() }
        let snapshot = MacroRunner.take(pasteboard)
        let before = pasteboard.changeCount
        EventPoster.key(EventPoster.keyCode(for: "c") ?? CGKeyCode(kVK_ANSI_C), flags: .maskCommand)
        // No notification exists for a clipboard change: a short, bounded wait only here.
        var copied = false
        for _ in 0..<25 {
            try? await Task.sleep(for: .milliseconds(20))
            if pasteboard.changeCount != before {
                copied = true
                break
            }
        }
        guard copied else { return notChanged(.noSelection) }
        try? await Task.sleep(for: .milliseconds(30))   // apps may write a copy in steps
        guard let text = pasteboard.string(forType: .string), !text.isEmpty else {
            MacroRunner.restore(snapshot, to: pasteboard)
            return notChanged(.noSelection)
        }
        let changed = change.apply(to: text)
        guard changed != text else {
            MacroRunner.restore(snapshot, to: pasteboard)
            return announce(change, changed: false)
        }
        let item = NSPasteboardItem()
        item.setString(changed, forType: .string)
        if let rich = Self.richText(pasteboard.data(forType: .rtf), old: text, new: changed) {
            item.setData(rich, forType: .rtf)
        }
        item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
        let own = pasteboard.changeCount
        EventPoster.key(EventPoster.keyCode(for: "v") ?? CGKeyCode(kVK_ANSI_V), flags: .maskCommand)
        // The app reads the paste a moment later; slow apps (Electron) need more than macros' 0.3 s,
        // or the user's old clipboard would be pasted instead (security review 2026-12-14).
        try? await Task.sleep(for: .milliseconds(600))
        if pasteboard.changeCount == own { MacroRunner.restore(snapshot, to: pasteboard) }
        announce(change)
    }

    /// TXT-12: bold, links, sizes stay when the change keeps the length (all but Clean Up Spaces
    /// and rare letters such as ß → SS): each formatting run gets its own changed characters.
    static func richText(_ data: Data?, old: String, new: String) -> Data? {
        guard let data, old.utf16.count == new.utf16.count,
              let text = NSMutableAttributedString(rtf: data, documentAttributes: nil), text.string == old else { return nil }
        let full = NSRange(location: 0, length: text.length)
        var runs: [NSRange] = []
        text.enumerateAttributes(in: full) { _, range, _ in runs.append(range) }
        let changed = new as NSString
        for range in runs { text.replaceCharacters(in: range, with: changed.substring(with: range)) }
        return text.rtf(from: full, documentAttributes: [:])
    }

    /// Success needs no alert: the text changing is the feedback; VoiceOver hears which change,
    /// or that the text was already like that.
    private func announce(_ change: TextChange, changed: Bool = true) {
        let spoken = changed ? String(localized: "Text changed: \(change.title)")
                             : String(localized: "No changes: the text was already like that")
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: spoken,
                                        .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    private func notChanged(_ failure: Failure) {
        let detail = switch failure {
        case .noSelection: String(localized: "No text is selected")
        case .password: String(localized: "A password field is active")
        case .terminal: String(localized: "Doesn't work in terminals")
        }
        HUD.shared.show(String(localized: "Text not changed"), detail: detail, symbol: "textformat",
                        kind: .off, category: .text)
    }
}

/// The focused element's selection through Accessibility (TXT-09).
private enum Selection {
    enum Outcome { case done, alreadyDone, empty, unsupported }

    /// Roles whose empty selection really means nothing is selected.
    private static let textRoles: Set<String> = [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole]

    static func focusedElement() -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.5)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let element = value as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.5)
        return element
    }

    static func isSecure(_ element: AXUIElement) -> Bool {
        string(element, kAXSubroleAttribute) == kAXSecureTextFieldSubrole
    }

    static func replace(in element: AXUIElement, with change: TextChange) async -> Outcome {
        guard let text = string(element, kAXSelectedTextAttribute) else { return .unsupported }
        if text.isEmpty {
            // Some apps (web views, Electron) report "" even with a selection: trust it only in
            // real text fields.
            return textRoles.contains(string(element, kAXRoleAttribute) ?? "") ? .empty : .unsupported
        }
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &settable) == .success,
              settable.boolValue else { return .unsupported }
        let changed = change.apply(to: text)
        guard changed != text else { return .alreadyDone }
        let range = selectedRange(element)
        guard AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, changed as CFString) == .success
        else { return .unsupported }
        // Some apps accept the call and ignore it: then the selection is still the old text.
        try? await Task.sleep(for: .milliseconds(50))
        guard string(element, kAXSelectedTextAttribute) != text else { return .unsupported }
        // The new text stays selected, as macOS's own Transformations leave it (TXT-09).
        if var range {
            range.length = changed.utf16.count
            if let value = AXValueCreate(.cfRange, &range) {
                AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, value)
            }
        }
        return .done
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private static func selectedRange(_ element: AXUIElement) -> CFRange? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        return AXValueGetValue(value as! AXValue, .cfRange, &range) ? range : nil
    }
}

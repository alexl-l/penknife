import AppKit
import KeyboardShortcuts
import Observation
import SwiftUI

/// The list of macros (R-35): a sibling of the clipboard panel. It takes the keyboard without
/// activating Penknife, so the app you were in stays in front and gets the macro.
@Observable
final class MacroPanelModel {
    let store: MacroStore
    /// The app in front when the panel opened: macros used there come first.
    var query = "" {
        didSet {
            selection = rows.first?.id
            chosen = false
            let count = rows.count
            announce(count == 0 ? String(localized: "No results") : String(localized: "\(count) results"))
        }
    }
    var selection: Macro.ID?
    /// The user picked the highlighted row (arrows, ⌥⌘ moves, a drag), not just the first row
    /// highlighted on open or after typing. Only then does ⌘⌫ ask to delete it (MAC-88, user
    /// 2026-12-04: "es raro que salga el aviso de delete macro si no tengo ninguno seleccionado").
    @ObservationIgnored var chosen = false
    /// Tab moved the keyboard from the search field to the list (MAC-89).
    var listFocused = false
    /// Where VoiceOver announcements are posted (the panel).
    @ObservationIgnored weak var announcer: NSWindow?

    func announce(_ message: String) {
        guard let announcer else { return }
        NSAccessibility.post(element: announcer, notification: .announcementRequested,
                             userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    var spokenSelection: String {
        rows.first { $0.id == selection }.map(Self.spoken) ?? ""
    }

    /// What VoiceOver says for a row: "Login, 4 steps, row 1 of 2".
    static func spoken(_ macro: Macro) -> String {
        let name = macro.name.isEmpty ? String(localized: "Untitled") : macro.name
        return "\(name), \(detail(macro).replacingOccurrences(of: " · ", with: ", "))"
    }

    /// Home / End: the first or the last row (GN-32).
    func jump(toEnd: Bool) {
        guard let id = toEnd ? rows.last?.id : rows.first?.id else { return }
        selection = id
        chosen = true
        lastKeyMove = .now
        // While the list has the keyboard VoiceOver moves to the row itself: no second announcement.
        if !listFocused { announce(spokenSelection) }
    }
    @ObservationIgnored var lastKeyMove = Date.distantPast

    init(store: MacroStore) {
        self.store = store
        selection = rows.first?.id
    }

    private func matches(_ macro: Macro) -> Bool {
        query.isEmpty || macro.name.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    /// One list in the editor's order (the user, 2026-11-22, didn't like the "In <app>" /
    /// "All" split: "se ve raro").
    var rows: [Macro] { store.macros.filter(matches) }

    /// ↑ on the first row goes to the last, ↓ on the last to the first (MAC-83, user 2026-12-03:
    /// "mover hacia arriba en el límite superior, va al límite inferior"; only this list).
    func move(_ step: Int) {
        let rows = rows
        guard !rows.isEmpty else { return }
        let index = rows.firstIndex { $0.id == selection }
        selection = rows[Self.wrapped(index, step, count: rows.count)].id
        chosen = true
        lastKeyMove = .now
        // While the list has the keyboard VoiceOver moves to the row itself: no second announcement.
        if !listFocused { announce(spokenSelection) }
    }

    static func wrapped(_ index: Int?, _ step: Int, count: Int) -> Int {
        guard let index else { return step > 0 ? 0 : count - 1 }
        return ((index + step) % count + count) % count
    }

    /// ⌥⌘↑ / ⌥⌘↓ (MAC-84): only without a search, when every macro shows.
    func moveSelected(_ step: Int) {
        guard query.isEmpty, let id = selection, let index = store.macros.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(.snappy(duration: 0.2)) { store.move(id, to: index + step) }
        chosen = true
        lastKeyMove = .now
    }

    static func detail(_ macro: Macro) -> String {
        var text = String(localized: "\(macro.steps.count) steps")
        if !macro.data.isEmpty {
            let next = macro.data.next >= macro.data.rows.count ? (macro.data.repeats ? 1 : macro.data.rows.count) : macro.data.next + 1
            text += " · " + String(localized: "row \(next) of \(macro.data.rows.count)")
        }
        return text
    }
}

final class MacroPanel: NSPanel, NSWindowDelegate {
    private let model: MacroPanelModel
    private weak var module: MacrosModule?
    private let onClose: () -> Void

    init(module: MacrosModule, onClose: @escaping () -> Void) {
        self.module = module
        self.onClose = onClose
        model = MacroPanelModel(store: module.store)
        super.init(contentRect: NSRect(x: 0, y: 0, width: PanelLayout.width, height: PanelLayout.minHeight),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        delegate = self
        model.announcer = self
        setAccessibilityLabel(String(localized: "Macros"))
        let view = MacroListView(model: model,
                                 run: { [weak self] id in self?.module?.runFromPanel(id) },
                                 edit: { [weak self] id in self?.module?.openEditor(id) },
                                 new: { [weak self] in self?.module?.openEditor(new: true) },
                                 duplicate: { [weak self] id in self?.duplicate(id) },
                                 remove: { [weak self] id in self?.confirmRemove(id) })
        contentView = Self.backing(NSHostingView(rootView: view))
    }

    /// Glass like the clipboard panel; opaque with Reduce Transparency, bordered with Increase Contrast.
    static func backing<V: View>(_ hosting: NSHostingView<V>) -> NSView {
        hosting.sizingOptions = []
        let workspace = NSWorkspace.shared
        if workspace.accessibilityDisplayShouldReduceTransparency || workspace.accessibilityDisplayShouldIncreaseContrast {
            let plain = NSView()
            plain.wantsLayer = true
            plain.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            plain.layer?.cornerRadius = 22
            plain.layer?.masksToBounds = true
            if workspace.accessibilityDisplayShouldIncreaseContrast {
                plain.layer?.borderWidth = 1
                plain.layer?.borderColor = NSColor.labelColor.cgColor
            }
            hosting.frame = plain.bounds
            hosting.autoresizingMask = [.width, .height]
            plain.addSubview(hosting)
            return plain
        }
        let glass = NSGlassEffectView()
        glass.cornerRadius = 22
        glass.contentView = hosting
        return glass
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func show() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let content = CGFloat(model.rows.count) * PanelLayout.rowHeight + 12
        let top = min(PanelLayout.maxHeight, (visible.height * 0.72).rounded(.down))
        setContentSize(NSSize(width: PanelLayout.width, height: min(max(PanelLayout.chrome + content, PanelLayout.minHeight), top)))
        setFrameOrigin(ClipboardPanel.origin(position: ClipboardPosition.current, mouse: mouse, visible: visible, size: frame.size))
        makeKeyAndOrderFront(nil)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, attachedSheet == nil, focusKey(event) || handle(event) { return }
        super.sendEvent(event)
    }

    /// Tab / ⇧Tab: search ↔ list; typing in the list goes back to the search (PanelFocus).
    private func focusKey(_ event: NSEvent) -> Bool {
        guard let action = PanelFocus.action(keyCode: Int(event.keyCode), characters: event.characters,
                                             flags: event.modifierFlags, listFocused: model.listFocused) else { return false }
        switch action {
        case .toggle:
            guard model.listFocused || !model.rows.isEmpty else { return true }
            model.listFocused.toggle()
            if model.listFocused {
                model.chosen = true
                makeFirstResponder(nil)
            } else {
                focusSearchField()
            }
            // Into the list VoiceOver moves to the row itself; back, it hears where it is.
            if !model.listFocused { model.announce(String(localized: "Search")) }
        case .type, .backspace:
            // The key itself goes on to the search field, caret at the end.
            model.listFocused = false
            focusSearchField()
            return false
        }
        return true
    }

    private func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let command = flags.contains(.command)
        switch Int(event.keyCode) {
        case 125 where command && flags.contains(.option): model.moveSelected(1)
        case 126 where command && flags.contains(.option): model.moveSelected(-1)
        case 125: model.move(1)
        case 126: model.move(-1)
        // Home / End: the list's only while it has the keyboard; else the search field's caret.
        case 115 where model.listFocused: model.jump(toEnd: false)
        case 119 where model.listFocused: model.jump(toEnd: true)
        case 53: close()
        case 36, 76:
            guard let id = model.selection else { return true }
            module?.runFromPanel(id)
        case 51 where command:
            // Nothing picked: ⌘⌫ is the search field's (it clears what was typed) (MAC-88).
            guard model.listFocused || model.chosen, let id = model.selection else { return false }
            confirmRemove(id)
        default:
            guard command, let key = event.charactersIgnoringModifiers?.lowercased() else { return false }
            switch key {
            case "e": if let id = model.selection { module?.openEditor(id) }
            case "n": module?.openEditor(new: true)
            case "d": if let id = model.selection { duplicate(id) }
            default:
                // ⌘1–⌘9 run that visible row, like the clipboard's (MAC-85).
                guard let digit = Int(key), (1...9).contains(digit), digit <= model.rows.count else { return false }
                module?.runFromPanel(model.rows[digit - 1].id)
            }
        }
        return true
    }

    private func duplicate(_ id: Macro.ID) {
        model.selection = model.store.duplicate(id) ?? id
        module?.refreshShortcuts()
    }

    private func confirmRemove(_ id: Macro.ID) {
        guard let macro = model.store.macro(id) else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Delete “\(macro.name)”?")
        alert.informativeText = String(localized: "This can't be undone.")
        let delete = alert.addButton(withTitle: String(localized: "Delete"))
        delete.hasDestructiveAction = true
        delete.keyEquivalent = "" // never the default: Return doesn't delete (ux-ui-designer)
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.addTouchBar()
        alert.beginSheetModal(for: self) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            MainActor.assumeIsolated {
                let rows = self.model.rows
                let index = rows.firstIndex { $0.id == id } ?? 0
                self.module?.forgetShortcut(id)
                self.model.store.remove(id)
                let left = self.model.rows
                self.model.selection = left.isEmpty ? nil : left[min(index, left.count - 1)].id
            }
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard attachedSheet == nil else { return }
        close()
    }

    private var closing = false

    override func close() {
        guard !closing else { return }
        closing = true
        super.close()
        contentView = nil
        onClose()
    }
}

struct MacroListView: View {
    @Bindable var model: MacroPanelModel
    let run: (Macro.ID) -> Void
    let edit: (Macro.ID) -> Void
    let new: () -> Void
    let duplicate: (Macro.ID) -> Void
    let remove: (Macro.ID) -> Void
    @FocusState private var searchFocused: Bool
    /// VoiceOver goes to the highlighted row while the list has the keyboard (GN-32).
    @AccessibilityFocusState private var spokenRow: Macro.ID?
    @State private var dragged: Macro.ID?
    @State private var dragStart = 0
    @State private var dragOffset: CGFloat = 0
    private static let space = "macroPanelRows"
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    private let selectedText = Color(nsColor: .alternateSelectedControlTextColor)

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("Search Macros", text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($searchFocused)
                    .accessibilityLabel("Search macros")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            Divider()
            if model.store.macros.isEmpty {
                empty
            } else if model.rows.isEmpty {
                Text("No results").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                list
            }
            Divider()
            footer
        }
        .onAppear { searchFocused = true }
        // Tab moves the keyboard to the list and back (MAC-89).
        .onChange(of: model.listFocused) { _, list in
            searchFocused = !list
            spokenRow = list ? model.selection : nil
        }
        .onChange(of: model.selection) { _, id in if model.listFocused { spokenRow = id } }
        .onChange(of: searchFocused) { _, focused in if focused { model.listFocused = false } }
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: "text.cursor").font(.system(size: 32)).foregroundStyle(.secondary).accessibilityHidden(true)
            Text("No Macros").font(.headline)
            Text("Create one to type text and keys for you.").foregroundStyle(.secondary)
            Button("New Macro", action: new)
                .buttonStyle(.borderedProminent)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var list: some View {
        let rows = model.rows
        return ScrollViewReader { proxy in
            ScrollView {
                // Not lazy: a LazyVStack kept the rows drawn before a search as they were (no
                // highlight, old ⌘N; measured 2026-12-04). A few dozen macros cost nothing.
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, macro in
                        // One view either way: the drag (MAC-84) only works without a search.
                        row(macro, number: index)
                            .offset(y: dragged == macro.id ? dragOffset : 0)
                            .zIndex(dragged == macro.id ? 1 : 0)
                            .simultaneousGesture(drag(macro.id), including: model.query.isEmpty ? .all : .subviews)
                    }
                }
                .coordinateSpace(.named(Self.space))
                .padding(.horizontal, 6)
                .padding(.vertical, 6)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Macros")
            }
            .onChange(of: model.selection) { _, id in if let id { proxy.scrollTo(id) } }
        }
    }

    /// Drag a row to reorder (MAC-84), as the clipboard's pins; only without a search.
    private func drag(_ id: Macro.ID) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.space))
            .onChanged { drag in
                let macros = model.store.macros
                if dragged == nil {
                    dragged = id
                    dragStart = macros.firstIndex { $0.id == id } ?? 0
                    model.selection = id
                    model.chosen = true
                }
                guard let current = macros.firstIndex(where: { $0.id == id }) else { return }
                let steps = Int((drag.translation.height / PanelLayout.rowHeight).rounded())
                let target = min(max(dragStart + steps, 0), macros.count - 1)
                if target != current {
                    withAnimation(.snappy(duration: 0.2)) { model.store.move(id, to: target) }
                }
                dragOffset = drag.translation.height - CGFloat(target - dragStart) * PanelLayout.rowHeight
            }
            .onEnded { _ in
                withAnimation(.snappy(duration: 0.2)) { dragOffset = 0 }
                dragged = nil
            }
    }

    private func row(_ macro: Macro, number: Int) -> some View {
        let selected = model.selection == macro.id
        // As a native list: accent fill while the list has the keyboard (Tab), grey while the
        // search field has it (GN-32, ux-ui-designer 2026-12-04).
        let emphasized = selected && model.listFocused
        let shortcut = KeyboardShortcuts.getShortcut(for: MacrosModule.shortcut(macro))?.description
        return HStack(spacing: 8) {
            Group {
                if let icon = macro.icon {
                    PinIconView(icon: icon, size: 16)
                } else {
                    Image(systemName: "play.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(emphasized ? selectedText : .secondary)
                }
            }
            .frame(width: 16)
            .accessibilityHidden(true)
            Text(macro.name.isEmpty ? String(localized: "Untitled") : macro.name)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(MacroPanelModel.detail(macro))
                .font(.caption.monospacedDigit())
                .foregroundStyle(emphasized ? selectedText : .secondary)
            if let shortcut {
                Text(shortcut)
                    .font(.caption)
                    .foregroundStyle(emphasized ? selectedText.opacity(0.8) : Color(nsColor: .tertiaryLabelColor))
            }
            if number < 9 {
                Text("⌘\(number + 1)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(emphasized ? selectedText : .secondary)
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(emphasized ? selectedText : .primary)
        .padding(.horizontal, 10)
        .frame(height: PanelLayout.rowHeight)
        .background(selected ? Color(nsColor: emphasized ? .selectedContentBackgroundColor : .unemphasizedSelectedContentBackgroundColor) : .clear,
                    in: RoundedRectangle(cornerRadius: 6))
        .overlay {
            if selected, contrast == .increased || differentiate {
                RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .labelColor), lineWidth: 2)
            }
        }
        .contentShape(Rectangle())
        .id(macro.id)
        .onHover { inside in
            if inside, Date.now.timeIntervalSince(model.lastKeyMove) > 0.4 { model.selection = macro.id }
        }
        .onTapGesture { if dragged == nil { run(macro.id) } }
        .contextMenu {
            Button("Run") { run(macro.id) }
            Button("Edit…") { edit(macro.id) }
            Button("Duplicate") { duplicate(macro.id) }
            Divider()
            Button("Delete…") { remove(macro.id) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(MacroPanelModel.spoken(macro))
        .accessibilityValue(Text("\(number + 1) of \(model.rows.count)"))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityFocused($spokenRow, equals: macro.id)
        .accessibilityAction { run(macro.id) }
        .accessibilityAction(named: Text("macros.edit")) { edit(macro.id) }
        .accessibilityAction(named: Text("Duplicate")) { duplicate(macro.id) }
        .accessibilityAction(named: Text("Move Up")) { move(macro.id, -1) }
        .accessibilityAction(named: Text("Move Down")) { move(macro.id, 1) }
        .accessibilityAction(named: Text("Delete")) { remove(macro.id) }
    }

    private func move(_ id: Macro.ID, _ step: Int) {
        guard let index = model.store.macros.firstIndex(where: { $0.id == id }) else { return }
        model.store.move(id, to: index + step)
    }

    private var footer: some View {
        HStack(spacing: 14) {
            hint("↩", "Run")
            hint("⌘E", "macros.edit")
            hint("⌘N", "New")
            Spacer()
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
    }

    private func hint(_ keys: String, _ title: LocalizedStringKey) -> some View {
        HStack(spacing: 4) {
            Text(keys).fontWeight(.medium)
            Text(title)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Asked before running

/// `{ask:Name}` answers and plan B for a gone pinned item: a small glass panel before the run.
/// Return runs, Esc cancels. It doesn't activate Penknife, so the app behind stays in front.
final class MacroPrompt: NSPanel, NSWindowDelegate {
    struct Field: Identifiable {
        let id: String
        let label: String
        var value: String
        var note: String?
    }

    private let done: ([String: String]?) -> Void
    private var finished = false

    init(title: String, fields: [Field], done: @escaping ([String: String]?) -> Void) {
        self.done = done
        super.init(contentRect: NSRect(x: 0, y: 0, width: 360, height: 100),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        delegate = self
        let view = MacroPromptView(title: title, fields: fields,
                                   run: { [weak self] answers in self?.end(answers) },
                                   cancel: { [weak self] in self?.end(nil) })
        let hosting = NSHostingView(rootView: view)
        let size = hosting.fittingSize
        contentView = MacroPanel.backing(hosting)
        setContentSize(NSSize(width: 360, height: size.height))
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func show() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        setFrameOrigin(ClipboardPanel.origin(position: .center, mouse: mouse, visible: visible, size: frame.size))
        makeKeyAndOrderFront(nil)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == 53 {
            end(nil)
            return
        }
        super.sendEvent(event)
    }

    func windowDidResignKey(_ notification: Notification) { end(nil) }

    private func end(_ answers: [String: String]?) {
        guard !finished else { return }
        finished = true
        close()
        contentView = nil
        done(answers)
    }
}

private struct MacroPromptView: View {
    let title: String
    @State var fields: [MacroPrompt.Field]
    let run: ([String: String]) -> Void
    let cancel: () -> Void
    @FocusState private var focus: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Details for “\(title)”").font(.headline)
            ForEach($fields) { $field in
                VStack(alignment: .leading, spacing: 4) {
                    Text(field.label).font(.callout).foregroundStyle(.secondary)
                    TextField(field.label, text: $field.value)
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                        .focused($focus, equals: field.id)
                        .onSubmit(submit)
                    if let note = field.note {
                        Text(note).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            HStack {
                Spacer()
                Button("Cancel", action: cancel)
                Button("Run", action: submit).keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 360)
        .onAppear { focus = fields.first?.id }
    }

    private func submit() {
        run(Dictionary(uniqueKeysWithValues: fields.map { ($0.id, $0.value) }))
    }
}

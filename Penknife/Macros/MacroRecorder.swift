import AppKit
import Carbon.HIToolbox
import KeyboardShortcuts
import Observation

/// Records what the user types, in any app, and turns it into macro steps (MAC-86, user
/// 2026-12-03: "una función de grabar el teclado … que guarde lo que yo hago como un macro").
/// Only while recording: one global key monitor (Accessibility, already granted), the lock and
/// sleep observers and a one-shot 10-minute limit. Keys typed while secure input is on (password
/// fields, Terminal's Secure Keyboard Entry) are dropped; a password typed in an app that doesn't
/// turn secure input on (e.g. some Terminal prompts) can't be told apart. A click on the menu bar
/// icon or the list shortcut (⌃⌥M) stops it; locking, sleeping, quitting or 10 minutes stop it too.
@Observable
final class MacroRecorder {
    static let shared = MacroRecorder()

    private(set) var isRecording = false
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var keys: [Recorded] = []
    @ObservationIgnored private var onStop: (([MacroStep]) -> Void)?
    @ObservationIgnored private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    @ObservationIgnored private var limit: Timer?
    /// Longest recording: nobody is left recording by mistake (security review 2026-12-03).
    static let maxDuration: TimeInterval = 600

    /// One key press as seen by the monitor.
    struct Recorded: Equatable {
        var code: Int
        var flags: NSEvent.ModifierFlags
        var characters: String
        var time: TimeInterval
    }

    /// Steps of one recording, at most (MAC-44: an imported macro can't have more either).
    static let maxSteps = 500

    func start(onStop: @escaping ([MacroStep]) -> Void) {
        guard !isRecording else { return }
        keys = []
        self.onStop = onStop
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.record(event) }
        }
        isRecording = true
        let stopper: (Notification) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.stop() } }
        let distributed = DistributedNotificationCenter.default()
        let workspace = NSWorkspace.shared.notificationCenter
        observers = [
            (distributed, distributed.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main, using: stopper)),
            (workspace, workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main, using: stopper)),
            (workspace, workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main, using: stopper)),
            (NotificationCenter.default, NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                                                                 object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.stop(deliver: false) }
            }),
        ]
        limit = Timer.scheduledTimer(withTimeInterval: Self.maxDuration, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
        let shortcut = KeyboardShortcuts.getShortcut(for: .macroList)?.description
        HUD.shared.show(String(localized: "Recording keys"),
                        detail: shortcut.map { String(localized: "Type in any app. Press \($0) to stop.") }
                            ?? String(localized: "Type in any app. Click the menu bar icon to stop."),
                        symbol: "record.circle", kind: .on, category: .macros)
    }

    /// Returns false when nothing was being recorded. `deliver` false (module off, quitting)
    /// throws the keys away instead of adding them to the macro.
    @discardableResult
    func stop(deliver: Bool = true) -> Bool {
        guard isRecording else { return false }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        for (center, observer) in observers { center.removeObserver(observer) }
        observers = []
        limit?.invalidate()
        limit = nil
        isRecording = false
        let steps = deliver ? Self.steps(from: keys) : []
        keys = []
        let done = onStop
        onStop = nil
        if deliver { done?(steps) }
        return true
    }

    private func record(_ event: NSEvent) {
        // Secure input on = a password field (or Secure Keyboard Entry) has the keyboard: skip.
        guard isRecording, !IsSecureEventInputEnabled(), !event.isARepeat || Self.isNamed(Int(event.keyCode)) else { return }
        keys.append(Recorded(code: Int(event.keyCode),
                             flags: event.modifierFlags.intersection([.command, .option, .control, .shift]),
                             characters: event.characters ?? "", time: event.timestamp))
        if keys.count >= Self.maxSteps { stop() }
    }

    /// Keys that are a Key step even without ⌘ or ⌃: Tab, Return, Esc, arrows, Delete, F-keys…
    static func isNamed(_ code: Int) -> Bool {
        named.contains(code)
    }

    private static let named: Set<Int> = [
        kVK_Tab, kVK_Return, kVK_ANSI_KeypadEnter, kVK_Escape, kVK_Delete, kVK_ForwardDelete,
        kVK_UpArrow, kVK_DownArrow, kVK_LeftArrow, kVK_RightArrow, kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown,
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12,
    ]

    /// Typed characters in a row become one Type Text step; Tab, Return, arrows and shortcuts
    /// (⌘ or ⌃) a Key step; a pause of 1 s or more a Wait step (rounded to 100 ms, ≤ 60 s).
    /// Delete right after typed text takes back its last character instead of being a step.
    static func steps(from keys: [Recorded]) -> [MacroStep] {
        var steps: [MacroStep] = []
        var text = ""
        var last: TimeInterval?
        func flush() {
            if !text.isEmpty { steps.append(.text(text)) }
            text = ""
        }
        for key in keys {
            if let last, key.time - last >= 1 {
                flush()
                let ms = min(Int(((key.time - last) * 10).rounded()) * 100, 60_000)
                steps.append(.wait(ms))
            }
            last = key.time
            let shortcut = key.flags.contains(.command) || key.flags.contains(.control)
            if key.code == kVK_Delete, !shortcut, key.flags.isEmpty, !text.isEmpty {
                text.removeLast()
            } else if shortcut || isNamed(key.code) {
                flush()
                steps.append(.key(MacroKey(code: key.code, modifiers: key.flags.rawValue)))
            } else if !key.characters.isEmpty, key.characters.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) {
                text += key.characters
            }
            // Anything else (a dead key waiting for its letter) adds nothing.
        }
        flush()
        return Array(steps.prefix(maxSteps))
    }
}

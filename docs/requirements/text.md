# Text — requirements (current behavior)

Source of truth for what Text (R-44) must do TODAY. The story (the user's words, the 9-agent round, what was rejected) stays in `docs/REQUIREMENTS.md` (R-44). Written 2026-12-14 when the module was built.

Code: TM = `Modules/TextModule.swift`, SC = `Core/Shortcuts.swift`, SM = `App/StatusMenu.swift`, CM = `Clipboard/ClipboardModule.swift`. Tests: `PenknifeTests/TextRulesTests.swift`.

## 1. Rules

### A. The module
- **TXT-01** A module of its own, "Text" / "Texto", on by default, after Macros; tile cyan `textformat` (designer: indigo looked like Lock Screen); summary "Select text in any app and press a shortcut to change its capital letters or clean up its spaces. Nothing leaves your Mac." Nothing runs, and nothing is watched, until one of its shortcuts or menu items is used. Needs Accessibility (no permission → the usual "Open Settings › Permissions" alert, category Text).
- **TXT-02** Six changes, each a global shortcut (changeable or removable in Settings › Text and Settings › Shortcuts): UPPERCASE / MAYÚSCULAS ⌃⌥U, lowercase / minúsculas ⌃⌥L, Capitalize Each Word / Cada Palabra En Mayúscula ⌃⌥T, Sentence case / Tipo oración ⌃⌥O, Clean Up Spaces / Limpiar espacios ⌃⌥E, Invert Case / Invertir mayúsculas ⌃⌥I. Settings › Text footer under the shortcuts: "Clean Up Spaces also joins the lines of text copied from a PDF." / "Limpiar espacios también une las líneas del texto copiado de un PDF." In the Penknife menu they sit in one submenu "Text" / "Texto" (MB-02), with their shortcuts shown. Verify: test.

### B. The changes (system language rules: Spanish/English letters, ñ, accents, emoji kept)
- **TXT-03** UPPERCASE / lowercase of the whole selection (ß → SS). Capitalize Each Word: first letter of every word in capitals, the rest small; an apostrophe inside a word keeps it one word ("Don't", "L'amour"); a hyphen starts a new word ("Anti-Virus"); no exceptions for articles or prepositions. Verify: test.
- **TXT-04** Sentence case: all small, except the first letter of the text, of each line, and after . ! ? … followed by a space (also after a closing quote). ¿ ¡ « ( before the letter don't count. "www.Google.com" or "3.5" are not sentence ends. Verify: test.
- **TXT-05** Clean Up Spaces: spaces and tabs in a row → one space; ends of lines trimmed; a line that doesn't end in . ! ? … : ; joins the next with a space; a word cut with a hyphen at a line end ("pala-" + "bra") is joined back when the next line starts with a small letter; two or more blank lines → one; lines starting a list (- • * – 1. 1)) keep their own line; Windows line ends become plain ones; a final line break is kept. Verify: test.
- **TXT-06** Invert Case: capitals ↔ small letters ("hOLA" → "Hola"). Verify: test.

### C. How the selection is changed
- **TXT-09** First through Accessibility: the focused element's selected text is read and replaced (the clipboard is not touched) and the new text stays selected. Used only when the app allows writing it and really applies it (checked 50 ms later: if the selection is still the old text, the app ignored it → TXT-10). An empty selection in a text field → "No text is selected". Verify: live (TextEdit, Notes, Safari field).
- **TXT-10** Otherwise (Chrome, Electron, Terminal…): after ⌘⌥⌃⇧ are up, ⌘C; if the clipboard doesn't change within 0.5 s nothing is selected → nothing is pasted. Then the changed text is pasted (⌘V) marked `TransientType` + `ConcealedType`, and 0.6 s later the user's clipboard comes back whole (every item and type), unless they copied something meanwhile. A change that leaves the text the same pastes nothing. Verify: live (Chrome field, clipboard holding an image comes back).
- **TXT-11** Clipboard History keeps nothing of TXT-10 (its watch is suspended while Text borrows the clipboard). Verify: live.
- **TXT-12** On the clipboard path, formatting (bold, links, sizes) is kept when the change keeps the length (all but Clean Up Spaces, and rare letters like ß). Verify: test + live (Notes in Chrome-less path is via TXT-09).
- **TXT-13** Password fields: nothing is read or changed (secure text field, or Secure Event Input on) → alert "Text not changed — A password field is active". No text ever goes to logs, disk or network.
- **TXT-15** Terminals (Terminal, iTerm, Warp, kitty, Alacritty, Ghostty, Hyper, WezTerm, Tabby, Rio): nothing is copied, pasted or changed → alert "Text not changed — Doesn't work in terminals" / "No funciona en terminales". Reason (QA 2026-12-14): there the selection is output and a paste goes to the command line, where its line break ran a changed command. Verify: live (Terminal, ⌃⌥U on selected output: alert, nothing typed).
- **TXT-14** Feedback: success has no alert (the text changing is the feedback); VoiceOver hears "Text changed: <change>" / "Texto cambiado: …", or "No changes: the text was already like that" / "Sin cambios: el texto ya estaba así"; hiding the alert type never silences VoiceOver (GN-18). Nothing selected → alert "Text not changed — No text is selected" / "Texto sin cambiar — No hay texto seleccionado" (category Text, can be hidden in General › Alerts). One change at a time; nothing while a macro runs.

## 2. Known limits
- On the clipboard path (Chrome, Safari web fields) the new text is not left selected: the cursor stays after it.
- The default keys use ⌃⌥, VoiceOver's own modifier (accessibility review 2026-12-14): with VoiceOver on, VO may take ⌃⌥U/L/T/O/E/I first. Kept for consistency with Penknife's other ⌃⌥ keys (user's choice); VoiceOver users can record other keys.
- The ⌘C of TXT-10 is made by the app, unmarked: third-party clipboard managers may keep the original selection (Penknife's own history doesn't, TXT-11).
- An app with no Accessibility at all and its own password field (not macOS's secure field, no Secure Event Input) can't be told apart: its selection would be copied (security review 2026-12-14, accepted: aborting there would break Electron apps).
- The Accessibility path writes plain text: in rich-text apps (TextEdit, Notes, Pages) a selection with mixed formatting may take the formatting of its start.
- Apps that copy the whole line when nothing is selected (VS Code) and report no Accessibility selection: the line is changed.

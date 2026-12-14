import AppKit
import KeyboardShortcuts
import Testing
@testable import Penknife

/// Text rules (docs/requirements/text.md). Only the pure changes and the defaults: nothing here
/// reads a selection, presses keys or touches the clipboard.
@MainActor
@Suite("Text rules")
struct TextRulesTests {
    let es = Locale(identifier: "es_ES")

    @Test("TXT-02 six changes, each with its own ⌃⌥ shortcut by default")
    func shortcuts() {
        typealias N = KeyboardShortcuts.Name
        #expect(TextChange.allCases == [.uppercase, .lowercase, .capitalize, .sentence, .spaces, .invert])
        let keys: [KeyboardShortcuts.Key] = [.u, .l, .t, .o, .e, .i]
        for (change, key) in zip(TextChange.allCases, keys) {
            #expect(change.shortcut.defaultShortcut == .init(key, modifiers: [.control, .option]), "\(change)")
        }
    }

    @Test("TXT-03 uppercase and lowercase keep accents, ñ and emoji")
    func upperLower() {
        #expect(TextChange.uppercase.apply(to: "año acción 👍🏽 straße", locale: es) == "AÑO ACCIÓN 👍🏽 STRASSE")
        #expect(TextChange.lowercase.apply(to: "ÁRBOL Ñandú", locale: es) == "árbol ñandú")
        // NFD accents (e + combining acute) stay one letter.
        #expect(TextChange.uppercase.apply(to: "e\u{301}lite", locale: es) == "E\u{301}LITE")
    }

    @Test("TXT-03 Capitalize Each Word")
    func capitalize() {
        let c = TextChange.capitalize
        #expect(c.apply(to: "la PRIMERA en mayúscula", locale: es) == "La Primera En Mayúscula")
        #expect(c.apply(to: "don't stop, l'amour", locale: es) == "Don't Stop, L'amour")
        #expect(c.apply(to: "anti-virus 3d (ñu) élite", locale: es) == "Anti-Virus 3d (Ñu) Élite")
        #expect(c.apply(to: "hola\nmundo", locale: es) == "Hola\nMundo")
    }

    @Test("TXT-04 Sentence case")
    func sentence() {
        let s = TextChange.sentence
        #expect(s.apply(to: "HOLA MUNDO. QUÉ TAL? bien", locale: es) == "Hola mundo. Qué tal? Bien")
        #expect(s.apply(to: "¿QUÉ? ¡NADA! «vale».", locale: es) == "¿Qué? ¡Nada! «Vale».")
        #expect(s.apply(to: "ver www.GOOGLE.com y 3.5 KG", locale: es) == "Ver www.google.com y 3.5 kg")
        #expect(s.apply(to: "uno\ndos", locale: es) == "Uno\nDos")
        #expect(s.apply(to: "3 COSAS", locale: es) == "3 cosas")
        #expect(s.apply(to: "fin.\" luego", locale: es) == "Fin.\" Luego")
    }

    @Test("TXT-05 Clean Up Spaces")
    func spaces() {
        let c = TextChange.spaces
        #expect(c.apply(to: "uno   dos\t tres  ") == "uno dos tres")
        // A PDF paragraph: lines joined, a hyphenated word put back, paragraphs kept.
        #expect(c.apply(to: "Este texto se cortó\nen dos líneas y una pala-\nbra.\n\n\n\nOtro párrafo.") ==
                "Este texto se cortó en dos líneas y una palabra.\n\nOtro párrafo.")
        // A line that ends a sentence, or a list, keeps its line break.
        #expect(c.apply(to: "Fin.\nOtra frase") == "Fin.\nOtra frase")
        #expect(c.apply(to: "Lista:\n- uno\n- dos\n1. tres") == "Lista:\n- uno\n- dos\n1. tres")
        #expect(c.apply(to: "a\r\nb\n") == "a b\n")
        #expect(c.apply(to: "Bien-\nEstar") == "Bien- Estar")
    }

    @Test("TXT-06 Invert Case")
    func invert() {
        #expect(TextChange.invert.apply(to: "hOLA mUNDO 123 Ñ", locale: es) == "Hola Mundo 123 ñ")
    }

    @Test("TXT-12 formatting is kept when the length doesn't change")
    func rich() throws {
        let source = NSMutableAttributedString(string: "hola ", attributes: [.font: NSFont.systemFont(ofSize: 12)])
        source.append(NSAttributedString(string: "mundo", attributes: [.font: NSFont.boldSystemFont(ofSize: 12)]))
        let data = try #require(source.rtf(from: NSRange(location: 0, length: source.length), documentAttributes: [:]))
        let out = try #require(TextModule.richText(data, old: "hola mundo", new: "HOLA MUNDO"))
        let result = try #require(NSAttributedString(rtf: out, documentAttributes: nil))
        #expect(result.string == "HOLA MUNDO")
        let bold = result.attribute(.font, at: 7, effectiveRange: nil) as? NSFont
        #expect(bold?.fontDescriptor.symbolicTraits.contains(.bold) == true)
        #expect(TextModule.richText(data, old: "hola mundo", new: "hola  mundo") == nil)
    }
}

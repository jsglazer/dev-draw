@testable import DevDraw
import DevDrawCore
import DevDrawRender
import Testing

#if os(macOS)
    import AppKit
#else
    import UIKit
#endif

/// Drives the real text view, in a window, the way the keyboard does.
@MainActor
private struct EditorFixture {
    let editor: LabelEditor
    let view: LabelTextView

    init(_ source: String, style: LabelStyle = LabelStyle(), width: CGFloat = 240) throws {
        editor = try LabelEditor(source: source, style: style, width: width)
        view = LabelTextView(editor: editor, cursorColor: .black)
        view.frame = CGRect(x: 0, y: 0, width: width, height: 400)
    }

    var shown: String { (editor.system.contentStorage.textStorage?.string ?? "").replacingOccurrences(of: "\u{FFFC}", with: "□") }
    var source: String { editor.session.source }

    func moveCaret(to position: Int) { view.displaySelection = position ..< position }

    func type(_ text: String) {
        for character in text {
            #if os(macOS)
                view.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0))
            #else
                view.insertText(String(character))
            #endif
        }
    }

    func backspace() {
        #if os(macOS)
            view.deleteBackward(nil)
        #else
            view.deleteBackward()
        #endif
    }

    func compose(_ text: String) {
        #if os(macOS)
            view.setMarkedText(text, selectedRange: NSRange(location: text.utf16.count, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #else
            view.setMarkedText(text, selectedRange: NSRange(location: text.utf16.count, length: 0))
        #endif
    }
}

private extension LabelTextView {
    func layoutNow() {
        #if os(macOS)
            layoutSubtreeIfNeeded()
        #else
            layoutIfNeeded()
        #endif
    }
}

@MainActor
@Suite(.serialized)
struct LabelEditorTests {
    /// The central promise of milestone 1: with no cursor in the label, the editor and the canvas lay it out identically.
    @Test func editorAndCanvasAgree() throws {
        var differences: [String] = []
        for label in try LabelFixture.load() {
            for width in LabelFixture.widths {
                let fixture = try EditorFixture(label.text, style: label.style, width: width)
                #expect(fixture.view.textLayoutManager != nil)
                let canvas = try LabelLayout(source: label.text, style: label.style, width: width).geometry
                if let difference = fixture.editor.geometry.difference(from: canvas) { differences.append("\(label.name) @ \(width): \(difference)") }
            }
        }
        #expect(differences.isEmpty, "\(differences.prefix(10).joined(separator: "\n"))")
    }

    /// A text view must not cut its text off at its own height: the shape grows the view only after the text is laid out.
    @Test func longTextIsLaidOutBeyondTheViewsHeight() throws {
        let source = String(repeating: "line\n", count: 100)
        let fixture = try EditorFixture(source)
        fixture.view.layoutNow()
        #expect(fixture.editor.geometry.lines.count == 101)
        fixture.moveCaret(to: 0)
        fixture.type("x\n")
        fixture.view.layoutNow()
        #expect(fixture.editor.geometry.lines.count == 102)
    }

    /// Reaching the same text by typing gives the same layout as opening it, so nothing is left over from earlier states.
    @Test func typedTextLaysOutLikeOpenedText() throws {
        for label in try LabelFixture.load() {
            let typed = try EditorFixture("", style: label.style)
            typed.type(label.text)
            #expect(typed.source == label.text, "\(label.name)")
            let composed = typed.editor.session.composed
            let canvas = try LabelLayout(composed, style: label.style, width: 240).geometry
            let difference = typed.editor.geometry.difference(from: canvas)
            #expect(difference == nil, "\(label.name)")
        }
    }

    @Test func typingAnEquationRendersItWhenTheCursorLeaves() throws {
        let fixture = try EditorFixture("")
        fixture.type("Let $x^2$")
        #expect(fixture.shown == "Let $x^2$")
        fixture.type(" be")
        #expect(fixture.shown == "Let □ be")
        #expect(fixture.source == "Let $x^2$ be")
        #expect(fixture.view.displaySelection == 8 ..< 8)
    }

    @Test func theCursorWalksIntoAnEquation() throws {
        let fixture = try EditorFixture("a $x$ b")
        #expect(fixture.shown == "a □ b")
        fixture.moveCaret(to: 3)
        #expect(fixture.shown == "a $x$ b")
        #expect(fixture.view.displaySelection == 5 ..< 5)
        fixture.backspace()
        #expect(fixture.source == "a $x b")
        fixture.type("y$")
        #expect(fixture.source == "a $xy$ b")
    }

    @Test func markersShowOnlyInTheParagraphOfTheCursor() throws {
        let fixture = try EditorFixture("# **T**\nbody *i*")
        #expect(fixture.shown == "T\nbody i")
        fixture.moveCaret(to: 4)
        #expect(fixture.shown == "T\nbody *i*")
        fixture.moveCaret(to: 0)
        #expect(fixture.shown == "# **T**\nbody i")
    }

    @Test func typingOverASelectionReplacesIt() throws {
        let fixture = try EditorFixture("one $x$ two")
        fixture.moveCaret(to: 0)
        fixture.view.displaySelection = 0 ..< 5
        #expect(fixture.shown == "one □ two")
        fixture.type("Z")
        #expect(fixture.source == "Z two")
    }

    @Test func anInputMethodIsNotDisturbed() throws {
        let fixture = try EditorFixture("ab $x$")
        fixture.moveCaret(to: 1)
        fixture.compose("´")
        #expect(fixture.source == "ab $x$")
        #expect(fixture.view.isComposing)
        fixture.compose("か")
        fixture.compose("かな")
        #expect(fixture.source == "ab $x$")
        #if os(macOS)
            fixture.view.insertText("仮", replacementRange: NSRange(location: NSNotFound, length: 0))
        #else
            fixture.compose("仮")
            fixture.view.unmarkText()
        #endif
        #expect(fixture.source == "a仮b $x$")
        #expect(!fixture.view.isComposing)
    }

    @Test func undoAndRedoGoThroughTheSource() throws {
        let fixture = try EditorFixture("a")
        fixture.moveCaret(to: 1)
        fixture.type(" $y$ b")
        let manager = try #require(fixture.view.undoManager)
        while manager.canUndo { manager.undo() }
        #expect(fixture.source == "a")
        #expect(fixture.shown == "a")
        while manager.canRedo { manager.redo() }
        #expect(fixture.source == "a $y$ b")
        #expect(fixture.shown == "a □ b")
    }

    @Test func deletingEverythingLeavesAnEditableLabel() throws {
        let fixture = try EditorFixture("ab")
        fixture.moveCaret(to: 2)
        for _ in 0 ..< 4 { fixture.backspace() }
        #expect(fixture.source == "")
        fixture.type("x\n\ny")
        #expect(fixture.source == "x\n\ny")
    }

    /// The fonts carry no line metrics, so this would otherwise end at the baseline.
    @Test func theCursorCoversTheLine() throws {
        let fixture = try EditorFixture("first\nsecond gy\nthird", style: LabelStyle(size: 16))
        fixture.moveCaret(to: 10)
        let line = fixture.editor.geometry.lines[1]
        #if os(macOS)
            var cursor = CGRect.null
            let layout = fixture.editor.system.layoutManager
            let start = try #require(layout.location(layout.documentRange.location, offsetBy: 10))
            layout.enumerateTextSegments(in: NSTextRange(location: start), type: .selection, options: []) { cursor = $1; _ = ($0, $2, $3); return true }
        #else
            let cursor = try fixture.view.caretRect(for: #require(fixture.view.selectedTextRange).end)
        #endif
        #expect(cursor.minY < line.baseline - 11 && cursor.minY > line.top - 1, "\(cursor) \(line)")
        #expect(cursor.maxY > line.baseline + 2 && cursor.maxY < line.baseline + 6)
    }

    #if os(macOS)
        @Test func pastingTextGoesIntoTheLabel() throws {
            let fixture = try EditorFixture("ab")
            fixture.moveCaret(to: 1)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString("XY", forType: .string)
            let item = NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
            #expect(fixture.view.validateUserInterfaceItem(item))
            fixture.view.paste(nil)
            #expect(fixture.source == "aXYb")
            fixture.view.displaySelection = 0 ..< 1
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString("$x^2$\tz\n", forType: .string)
            fixture.view.pasteAsPlainText(nil)
            #expect(fixture.source.hasPrefix("$x^2$"), "\(fixture.source)")
            #expect(fixture.source.hasSuffix("XYb"), "\(fixture.source)")
            #expect(fixture.editor.session.canUndo)
        }
    #endif

    @Test func theViewNeverLeavesTextKit2() throws {
        let fixture = try EditorFixture("a $x$ **b**")
        fixture.type("$y$ ")
        fixture.view.displaySelection = 0 ..< 2
        #expect(fixture.view.textLayoutManager === fixture.editor.system.layoutManager)
    }
}

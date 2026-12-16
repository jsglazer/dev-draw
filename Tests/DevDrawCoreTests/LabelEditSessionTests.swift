@testable import DevDrawCore
import Testing

/// A stand-in for the text view: it holds only what it was last told to show, and edits it blindly.
private struct FakeTextView {
    var session: LabelEditSession
    private(set) var text: [UInt16]
    var caret: Int

    init(_ source: String) throws {
        session = try LabelEditSession(source: source) { !$0.latex.contains("bad") }
        let end = session.composed.length
        session.viewDidSelect(end ..< end)
        text = Array(session.composed.text.utf16)
        caret = session.displaySelection.lowerBound
    }

    var string: String { String(decoding: text, as: UTF16.self) }

    mutating func replaceWithoutCommit(_ range: Range<Int>, with new: String) {
        text.replaceSubrange(range, with: Array(new.utf16))
        session.viewDidReplace(range, with: new)
        caret = range.lowerBound + new.utf16.count
    }

    @discardableResult
    mutating func commit() -> Bool {
        let accepted = session.commit(caret: caret)
        refresh()
        return accepted
    }

    mutating func refresh() {
        text = Array(session.composed.text.utf16)
        caret = session.displaySelection.lowerBound
    }

    mutating func type(_ new: String) {
        for character in new {
            let selection = session.displaySelection
            replaceWithoutCommit(selection, with: String(character))
            commit()
        }
    }

    mutating func backspace() {
        guard caret > 0 else { return }
        replaceWithoutCommit(caret - 1 ..< caret, with: "")
        commit()
    }

    mutating func select(_ range: Range<Int>) {
        session.viewDidSelect(range)
        if range.isEmpty { refresh() }
    }
}

struct LabelEditSessionTests {
    @Test func typingAnEquationRendersItWhenTheCursorLeaves() throws {
        var view = try FakeTextView("")
        view.type("Let $x^2$")
        #expect(view.string == "Let $x^2$")
        view.type(" be")
        #expect(view.string == "Let \u{FFFC} be")
        #expect(view.session.source == "Let $x^2$ be")
    }

    @Test func walkingLeftIntoAnEquationShowsItsSourceWithTheCursorAtItsEnd() throws {
        var view = try FakeTextView("a $x$ b")
        #expect(view.string == "a \u{FFFC} b")
        view.select(3 ..< 3)
        #expect(view.string == "a $x$ b")
        #expect(view.caret == 5)
        view.backspace()
        #expect(view.session.source == "a $x b")
    }

    @Test func typingInOneParagraphLeavesTheMarkersOfAnother() throws {
        var view = try FakeTextView("# **T**\nbody")
        #expect(view.string == "T\nbody")
        view.type("!")
        #expect(view.session.source == "# **T**\nbody!")
        view.select(0 ..< 0)
        #expect(view.string == "# **T**\nbody!")
    }

    @Test func returnSplitsAParagraph() throws {
        var view = try FakeTextView("ab")
        view.select(1 ..< 1)
        view.type("\n")
        #expect(view.session.source == "a\nb")
        #expect(view.caret == 2)
    }

    @Test func theInvisibleCharacterOnAnEmptyLineIsNeverPartOfTheSource() throws {
        var view = try FakeTextView("a\n")
        #expect(view.string == "a\n\u{200B}")
        #expect(view.caret == 2)
        view.type("b")
        #expect(view.session.source == "a\nb")
        #expect(view.string == "a\nb")
        view.backspace()
        // Deleting forward over it does nothing.
        view.replaceWithoutCommit(2 ..< 3, with: "")
        view.commit()
        #expect(view.session.source == "a\n")
        #expect(view.string == "a\n\u{200B}")
        #expect(view.session.sourceText(of: 0 ..< 3) == "a\n")
    }

    @Test func aReportWiderThanTheEditIsTrimmed() throws {
        var view = try FakeTextView("")
        // Typing "S" before the invisible character, reported as if both had been replaced.
        view.replaceWithoutCommit(0 ..< 1, with: "S\u{200B}")
        view.caret = 1
        view.commit()
        #expect(view.session.source == "S")
        var other = try FakeTextView("**a** b\nend")
        other.replaceWithoutCommit(0 ..< 3, with: "a, b")
        other.commit()
        #expect(other.session.source == "**a,** b\nend")
    }

    @Test func deletingASelectedPhraseTakesItsHiddenMarkersToo() throws {
        var view = try FakeTextView("a **bold** c\nlast")
        view.select(2 ..< 6)
        view.replaceWithoutCommit(2 ..< 6, with: "")
        view.commit()
        #expect(view.session.source == "a  c\nlast")
    }

    @Test func deletingPartOfAPhraseKeepsItsMarkers() throws {
        var view = try FakeTextView("a **bold** c\nlast")
        view.replaceWithoutCommit(2 ..< 4, with: "")
        view.commit()
        #expect(view.session.source == "a **ld** c\nlast")
    }

    @Test func selectingEverythingCopiesAndReplacesTheWholeSource() throws {
        var view = try FakeTextView("# **T** $x$\n- [a](b)\nend")
        let all = 0 ..< view.session.composed.length
        #expect(view.session.sourceText(of: all) == view.session.source)
        view.replaceWithoutCommit(all, with: "new")
        view.commit()
        #expect(view.session.source == "new")
    }

    @Test func copyingAnEquationCopiesItsLatex() throws {
        let view = try FakeTextView("a $x$ b\nend")
        #expect(view.session.sourceText(of: 2 ..< 3) == "$x$")
    }

    @Test func selectingDoesNotChangeWhatIsRevealed() throws {
        var view = try FakeTextView("a $x$ b\n**end**")
        let before = view.string
        view.select(0 ..< 5)
        #expect(view.session.composed.text == before)
    }

    @Test func anInputMethodIsCommittedOnce() throws {
        var view = try FakeTextView("**b** x\nend")
        // The way a dead key or a Japanese input method replaces its own text before it settles.
        let at = view.caret
        view.replaceWithoutCommit(at ..< at, with: "k")
        view.replaceWithoutCommit(at ..< at + 1, with: "か")
        view.replaceWithoutCommit(at ..< at + 1, with: "かな")
        #expect(view.session.source == "**b** x\nend")
        view.replaceWithoutCommit(at ..< at + 2, with: "仮名")
        view.commit()
        #expect(view.session.source == "**b** x\nend仮名")
        view.session.undo()
        #expect(view.session.source == "**b** x\nend")
    }

    @Test func anInputMethodMayReplaceTextAroundItsOwn() throws {
        var view = try FakeTextView("abcdef")
        view.select(3 ..< 3)
        view.replaceWithoutCommit(3 ..< 3, with: "X")
        view.replaceWithoutCommit(2 ..< 6, with: "YZ")
        view.replaceWithoutCommit(1 ..< 2, with: "")
        view.commit()
        #expect(view.session.source == "aYZf")
    }

    @Test("Clicking beside hidden markers puts the cursor where typing is expected", arguments: [
        (0, 4), (1, 7), (2, 8), (3, 9), (4, 10), (5, 15),
    ])
    func caretBesideHiddenMarkers(display: Int, source: Int) throws {
        // Shown as "a\nb c\nend"
        let composed = try ComposedLabel(ParsedLabel("# **a**\nb **c**\nend")) { _ in true }
        #expect(composed.text == "a\nb c\nend")
        #expect(composed.sourcePosition(ofCaret: display) == source)
    }

    @Test func pastedTextIsCleaned() throws {
        var view = try FakeTextView("ab")
        view.select(1 ..< 1)
        view.replaceWithoutCommit(1 ..< 1, with: "x\r\n\ty\u{7}")
        view.commit()
        #expect(view.session.source == "ax\n    yb")
        #expect(view.caret == 8)
    }

    @Test func anEditThatWouldBeTooLongIsRefused() throws {
        let full = String(repeating: "a", count: LabelLimits.maxLabelLength)
        var view = try FakeTextView(full)
        view.replaceWithoutCommit(5 ..< 5, with: "b")
        #expect(view.commit() == false)
        #expect(view.session.source == full)
        #expect(view.string == full)
    }

    @Test func undoGroupsAWordAndRedoRestoresIt() throws {
        var view = try FakeTextView("")
        view.type("one two")
        view.session.undo()
        #expect(view.session.source == "one ")
        view.session.undo()
        view.session.undo()
        #expect(view.session.source == "")
        #expect(!view.session.canUndo)
        while view.session.canRedo { view.session.redo() }
        #expect(view.session.source == "one two")
    }

    @Test("Random editing keeps the view and the source in step, and undoes completely", arguments: UInt64(1) ... 60)
    func random(seed: UInt64) throws {
        var random = SeededRandom(seed: seed)
        let snippets = ["a", " ", "\n", "$", "$x$", "$$y$$", "**", "*b*", "`", "# ", "- ", "\\", "[t](u)", "$bad$", "é😀", "1. ", "$$\nz\n$$", "\t"]
        let start = (0 ..< 12).map { _ in snippets.randomElement(using: &random) ?? "" }.joined()
        var view = try FakeTextView(start)
        let original = view.session.source
        for _ in 0 ..< 60 {
            let length = view.session.composed.length
            let a = Int.random(in: 0 ... length, using: &random)
            let b = min(length, a + Int.random(in: 0 ... 4, using: &random))
            if Bool.random(using: &random) { view.select(a ..< a) }
            let now = view.session.composed.length
            let range = min(a, now) ..< min(max(a, b), now)
            let removed = Array(view.text[range])
            let expectedRemoval = view.session.composed.sourceRange(of: range)
            let units = Array(view.session.source.utf16)
            var new = Bool.random(using: &random) ? snippets.randomElement(using: &random) ?? "" : ""
            // Text that is the same on both sides is not part of the edit; `aReportWiderThanTheEditIsTrimmed` covers that.
            if !removed.isEmpty, removed.first == new.utf16.first || removed.last == new.utf16.last { new = "" }
            view.replaceWithoutCommit(range, with: new)
            view.commit()
            let expected = String(decoding: units[..<expectedRemoval.lowerBound] + Array(LabelSource.normalized(new).utf16)
                + units[expectedRemoval.upperBound...], as: UTF16.self)
            #expect(view.session.source == expected)
            let fresh = try ComposedLabel(ParsedLabel(view.session.source), reveal: view.session.composed.reveal) { !$0.latex.contains("bad") }
            #expect(view.string == fresh.text)
            // The cursor survives a round trip through the display.
            let caret = view.session.selection.lowerBound
            #expect(view.session.composed.sourcePosition(ofCaret: view.session.displaySelection.lowerBound) == caret)
        }
        let final = view.session.source
        while view.session.canUndo { view.session.undo() }
        #expect(view.session.source == original)
        while view.session.canRedo { view.session.redo() }
        #expect(view.session.source == final)
    }
}

/// SplitMix64: the same seed gives the same edits on every run and platform.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

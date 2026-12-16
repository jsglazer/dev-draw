@testable import DevDrawCore
import Testing

struct ShortcutTests {
    private let commands: [ShortcutFile.Command] = [
        .init(id: "duplicate", standard: KeyShortcut("d")), .init(id: "group", standard: KeyShortcut("g")), .init(
            id: "ungroup",
            standard: KeyShortcut("g", [.command, .shift]),
        ),
        .init(id: "rectangle", standard: nil),
    ]

    private func read(_ text: String) -> ShortcutFile { ShortcutFile(commands, reading: Array(text.utf8)) }

    @Test("Shortcuts as text", arguments: [
        ("cmd+d", KeyShortcut("d")), ("Shift + CMD + D", KeyShortcut("d", [.command, .shift])), ("ctrl+alt+f5", KeyShortcut("f5", [.control, .option])),
        ("cmd+plus", KeyShortcut("plus")), ("cmd+]", KeyShortcut("]")), ("command+option+up", KeyShortcut("up", [.command, .option])), (
            "f2",
            KeyShortcut("f2", [])
        ),
    ])
    func text(text: String, shortcut: KeyShortcut) {
        #expect(KeyShortcut(text: text) == shortcut)
        #expect(KeyShortcut(text: shortcut.text) == shortcut)
    }

    @Test(arguments: ["", "cmd", "cmd+", "cmd++", "cmd+dd", "hyper+d", "d+cmd", "cmd+f13"])
    func notAShortcut(text: String) { #expect(KeyShortcut(text: text) == nil) }

    @Test func symbols() {
        #expect(KeyShortcut("d", [.command, .shift, .option, .control]).symbols == "⌃⌥⇧⌘D")
        #expect(KeyShortcut("plus").symbols == "⌘+")
    }

    @Test func theTemplateHoldsEveryCommandAndChangesNothing() {
        let template = ShortcutFile.template(commands)
        #expect(ShortcutFile(commands, reading: template) == ShortcutFile(commands))
        #expect(String(decoding: template, as: UTF8.self) == """
        {
          "duplicate": "cmd+d",
          "group": "cmd+g",
          "ungroup": "shift+cmd+g",
          "rectangle": ""
        }

        """)
    }

    @Test func aFileChangesOnlyWhatItNames() {
        let file = read(#"{"duplicate": "cmd+e", "rectangle": "ctrl+r", "group": ""}"#)
        #expect(file.problems.isEmpty)
        #expect(file.shortcuts == ["duplicate": KeyShortcut("e"), "rectangle": KeyShortcut("r", .control), "ungroup": KeyShortcut("g", [.command, .shift])])
    }

    @Test func aChosenShortcutIsTakenFromTheCommandThatHasItAsStandard() {
        let file = read(#"{"rectangle": "cmd+d"}"#)
        #expect(file.problems.isEmpty && file.shortcuts["rectangle"] == KeyShortcut("d") && file.shortcuts["duplicate"] == nil)
        // Two that swap keep one each.
        let swapped = read(#"{"duplicate": "cmd+g", "group": "cmd+d"}"#)
        #expect(swapped.problems.isEmpty && swapped.shortcuts["duplicate"] == KeyShortcut("g") && swapped.shortcuts["group"] == KeyShortcut("d"))
    }

    @Test func theSecondOwnerOfAShortcutGetsNone() {
        let file = read(#"{"duplicate": "cmd+e", "group": "cmd+e"}"#)
        #expect(file.shortcuts["duplicate"] == KeyShortcut("e") && file.shortcuts["group"] == nil)
    }

    @Test func sharedShortcutsCannotBeTaken() {
        let file = ShortcutFile(commands, reserved: [KeyShortcut("s"): "Save"], reading: Array(#"{"duplicate": "cmd+s"}"#.utf8))
        #expect(file.problems.count == 1 && file.problems[0].contains("Save") && file.shortcuts["duplicate"] == KeyShortcut("d"))
    }

    @Test("What is wrong is reported, and the rest still counts", arguments: [
        (#"{"nope": "cmd+k", "duplicate": "cmd+e"}"#, "no command \"nope\"", "e"), (#"{"group": "cmd", "duplicate": "cmd+e"}"#, "\"group\"", "e"),
        (#"{"group": 5, "duplicate": "cmd+e"}"#, "\"group\"", "e"), (#"{"group": "g", "duplicate": "cmd+e"}"#, "needs cmd or ctrl", "e"),
        (#"{"duplicate": "cmd+e", "group": "cmd+e"}"#, "used for both", "e"), ("{\"duplicate\": \"cmd+e\"", "Line 1", "d"), ("[]", "curly brackets", "d"),
    ])
    func problems(text: String, message: String, duplicate: String) {
        let file = read(text)
        #expect(file.problems.count == 1 && file.problems[0].contains(message), "\(file.problems)")
        #expect(file.shortcuts["duplicate"] == KeyShortcut(duplicate))
        #expect(Set(file.shortcuts.values).count == file.shortcuts.count)
    }
}

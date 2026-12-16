/// A key with modifiers, written as `cmd+shift+d`.
public struct KeyShortcut: Hashable, Sendable {
    public struct Modifiers: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let control = Modifiers(rawValue: 1)
        public static let option = Modifiers(rawValue: 2)
        public static let shift = Modifiers(rawValue: 4)
        public static let command = Modifiers(rawValue: 8)
    }

    /// Keys without a character of their own, by the name they have in the file. The plus sign is one, because it separates the parts.
    public static let names = ["up", "down", "left", "right", "return", "delete", "space", "tab", "plus"] + (1 ... 12).map { "f\($0)" }

    /// A single character, in lower case, or one of `names`.
    public let key: String
    public let modifiers: Modifiers

    private static let words: [(Modifiers, [String], String)] = [
        (.control, ["ctrl", "control"], "⌃"), (.option, ["alt", "option", "opt"], "⌥"), (.shift, ["shift"], "⇧"), (.command, ["cmd", "command"], "⌘"),
    ]

    public init(_ key: String, _ modifiers: Modifiers = .command) {
        self.key = key
        self.modifiers = modifiers
    }

    /// Nil if the text is not a shortcut.
    public init?(text: String) {
        var parts = text.lowercased().split(separator: "+", omittingEmptySubsequences: false).map { $0.filter { !$0.isWhitespace } }
        guard let key = parts.popLast(), key.count == 1 || Self.names.contains(key) else { return nil }
        var modifiers: Modifiers = []
        for part in parts {
            guard let word = Self.words.first(where: { $0.1.contains(part) }) else { return nil }
            modifiers.insert(word.0)
        }
        self.init(key, modifiers)
    }

    /// As it is written in the file.
    public var text: String { (Self.words.filter { modifiers.contains($0.0) }.map { $0.1[0] } + [key]).joined(separator: "+") }

    /// As it is shown in menus.
    public var symbols: String {
        let keys = ["up": "↑", "down": "↓", "left": "←", "right": "→", "return": "↩", "delete": "⌫", "space": "Space", "tab": "⇥", "plus": "+"]
        return Self.words.filter { modifiers.contains($0.0) }.map(\.2).joined() + (keys[key] ?? key.uppercased())
    }

    /// Typing on a selected shape writes into it, so a plain letter cannot also be a command.
    var isUsable: Bool { !modifiers.isDisjoint(with: [.command, .control]) || (key.hasPrefix("f") && key.count > 1) }
}

/// The file in which the user sets shortcuts: one line per command, such as `"duplicate": "cmd+d"`. An empty text means none.
public struct ShortcutFile: Equatable, Sendable {
    public struct Command: Equatable, Sendable {
        public let id: String
        public let standard: KeyShortcut?

        public init(id: String, standard: KeyShortcut?) {
            self.id = id
            self.standard = standard
        }
    }

    public private(set) var shortcuts: [String: KeyShortcut] = [:]
    /// What is wrong with the file. Everything else in it still counts.
    public private(set) var problems: [String] = []

    /// The standard shortcuts.
    public init(_ commands: [Command]) { shortcuts = Self.standard(commands) }

    private static func standard(_ commands: [Command]) -> [String: KeyShortcut] {
        Dictionary(commands.compactMap { command in command.standard.map { (command.id, $0) } }) { first, _ in first }
    }

    /// Reads the file. Commands that it leaves out, or gives something unusable, keep their standard shortcut.
    /// - Parameter reserved: shortcuts that cannot be changed, with the names of their commands.
    public init(_ commands: [Command], reserved: [KeyShortcut: String] = [:], reading bytes: [UInt8]) {
        self.init(commands)
        let root: JSONValue
        do { root = try JSONParser.parse(bytes).root } catch {
            problems = ["Line \(error.line): \(error.message) The standard shortcuts are used until this is fixed."]
            return
        }
        guard case let .object(members) = root else {
            problems = ["The file must be an object in curly brackets. The standard shortcuts are used until this is fixed."]
            return
        }
        var chosen: [String: KeyShortcut?] = [:]
        var owners: [KeyShortcut: String] = [:]
        for member in members {
            guard commands.contains(where: { $0.id == member.key }) else {
                problems.append("There is no command \"\(member.key)\".")
                continue
            }
            if member.value.string == "" { chosen[member.key] = .some(nil); continue }
            guard let text = member.value.string, let shortcut = KeyShortcut(text: text) else {
                problems.append("\"\(member.key)\": write a shortcut such as \"cmd+shift+d\", or \"\" for none.")
                continue
            }
            guard shortcut.isUsable else {
                problems.append("\"\(member.key)\": \(text) needs cmd or ctrl, because plain keys write into the selected shape.")
                continue
            }
            if let owner = reserved[shortcut] {
                problems.append("\"\(member.key)\": \(text) always means \(owner).")
                continue
            }
            if let owner = owners[shortcut] {
                problems.append("\(text) is used for both \"\(owner)\" and \"\(member.key)\". Only the first gets it.")
                chosen[member.key] = .some(nil)
                continue
            }
            owners[shortcut] = member.key
            chosen[member.key] = shortcut
        }
        // What the user chose for one command takes it away from another that only has it as its standard.
        shortcuts = shortcuts.filter { chosen[$0.key] == nil && owners[$0.value] == nil }
        for (id, shortcut) in chosen { shortcuts[id] = shortcut }
    }

    /// A file with every command and its standard shortcut, to start from.
    public static func template(_ commands: [Command]) -> [UInt8] {
        let lines = commands.map { "  " + JSONMember($0.id, .string($0.standard?.text ?? "")).compactText }
        return Array(("{\n" + lines.joined(separator: ",\n") + "\n}\n").utf8)
    }
}

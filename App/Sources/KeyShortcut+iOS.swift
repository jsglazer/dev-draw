#if os(iOS)
    import DevDrawCore
    import UIKit

    extension KeyShortcut {
        /// The key as UIKit names it.
        var input: String {
            let names = [
                "up": UIKeyCommand.inputUpArrow, "down": UIKeyCommand.inputDownArrow, "left": UIKeyCommand.inputLeftArrow,
                "right": UIKeyCommand.inputRightArrow, "return": "\r", "delete": "\u{8}", "space": " ", "tab": "\t", "plus": "+",
                "f1": UIKeyCommand.f1, "f2": UIKeyCommand.f2, "f3": UIKeyCommand.f3, "f4": UIKeyCommand.f4, "f5": UIKeyCommand.f5, "f6": UIKeyCommand.f6,
                "f7": UIKeyCommand.f7, "f8": UIKeyCommand.f8, "f9": UIKeyCommand.f9, "f10": UIKeyCommand.f10, "f11": UIKeyCommand.f11,
                "f12": UIKeyCommand.f12,
            ]
            return names[key] ?? key
        }

        var flags: UIKeyModifierFlags {
            var flags: UIKeyModifierFlags = []
            if modifiers.contains(.command) { flags.insert(.command) }
            if modifiers.contains(.shift) { flags.insert(.shift) }
            if modifiers.contains(.option) { flags.insert(.alternate) }
            if modifiers.contains(.control) { flags.insert(.control) }
            return flags
        }
    }
#endif

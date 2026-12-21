#if os(iOS)
    import DevDrawCore
    import UIKit

    /// What the keys of a keyboard do.
    extension CanvasView {
        override var canBecomeFirstResponder: Bool { canEdit }

        override var keyCommands: [UIKeyCommand]? {
            func command(_ input: String, _ modifiers: UIKeyModifierFlags, _ action: Selector, _ id: String? = nil) -> UIKeyCommand {
                let command = UIKeyCommand(action: action, input: input, modifierFlags: modifiers, propertyList: id)
                command.wantsPriorityOverSystemBehavior = true
                return command
            }
            let chosen = AppCommand.all.compactMap { entry -> UIKeyCommand? in
                guard let key = Shortcuts.shared[entry.command] else { return nil }
                let command = command(key.input, key.flags, #selector(performCommand), entry.id)
                // iPadOS lists these while the Command key is held down.
                command.discoverabilityTitle = entry.title
                return command
            }
            // While a label is open, these belong to its text.
            guard textView == nil else { return chosen }
            let arrows = [UIKeyCommand.inputLeftArrow, UIKeyCommand.inputRightArrow, UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow]
            let plain = model.selection.isEmpty ? AppCommand.plainKeys.map { command($0.key, [], #selector(performPlainKey)) } : []
            return chosen + plain + arrows.flatMap { [command($0, [], #selector(nudge)), command($0, .shift, #selector(nudge))] } + [
                command("\u{8}", [], #selector(deleteSelection)), command(UIKeyCommand.inputDelete, [], #selector(deleteSelection)),
                command("\r", [], #selector(editSelection)), command(UIKeyCommand.inputEscape, [], #selector(escape)),
            ]
        }

        override func copy(_: Any?) { model.perform(.copy) }
        override func cut(_: Any?) { model.perform(.cut) }
        override func paste(_: Any?) { model.perform(.paste) }
        override func selectAll(_: Any?) { model.perform(.selectAll) }

        override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
            switch action {
            case #selector(copy(_:)): model.canPerform(.copy)
            case #selector(cut(_:)): model.canPerform(.cut)
            case #selector(paste(_:)): model.canPerform(.paste)
            case #selector(selectAll(_:)): model.canPerform(.selectAll)
            default: super.canPerformAction(action, withSender: sender)
            }
        }

        @objc func nudge(_ command: UIKeyCommand) {
            let step = command.modifierFlags.contains(.shift) ? 10.0 : 1
            switch command.input {
            case UIKeyCommand.inputLeftArrow: model.nudge(x: -step, y: 0)
            case UIKeyCommand.inputRightArrow: model.nudge(x: step, y: 0)
            case UIKeyCommand.inputUpArrow: model.nudge(x: 0, y: -step)
            default: model.nudge(x: 0, y: step)
            }
        }

        @objc func deleteSelection() { if model.corners.isEmpty { model.perform(.delete) } else { model.undo() } }
        @objc func performCommand(_ key: UIKeyCommand) {
            guard let id = key.propertyList as? String, let entry = AppCommand.all.first(where: { $0.id == id }) else { return }
            model.perform(entry.command)
        }

        @objc func performPlainKey(_ key: UIKeyCommand) { if let input = key.input { _ = model.performPlainKey(input) } }

        @objc func escape() {
            if !model.corners.isEmpty { model.dropPolygon() } else if model.tool != .select { model.tool = .select } else { model.select([]) }
        }

        @objc func editSelection() {
            if !model.corners.isEmpty { return model.finishPolygon() }
            if model.selection.count == 1, let object = model.selection.first.flatMap(model.session.drawing.object) { beginEditing(object) }
        }
    }
#endif

#if os(iOS)
    import DevDrawCore
    import UIKit
    import UniformTypeIdentifiers

    /// Pictures that are dragged here from the image library, Files or another app.
    extension CanvasView: UIDropInteractionDelegate {
        func dropInteraction(_: UIDropInteraction, canHandle session: any UIDropSession) -> Bool {
            isFromLibrary(session) || session.hasItemsConforming(toTypeIdentifiers: [UTType.image.identifier])
        }

        /// Only this app's own drags carry such a text, and only they come with a local session.
        private func isFromLibrary(_ session: any UIDropSession) -> Bool { session.localDragSession != nil && session.canLoadObjects(ofClass: NSString.self) }

        func dropInteraction(_: UIDropInteraction, sessionDidUpdate _: any UIDropSession) -> UIDropProposal { UIDropProposal(operation: .copy) }

        func dropInteraction(_: UIDropInteraction, performDrop session: any UIDropSession) {
            let point = pagePoint(of: session)
            guard isFromLibrary(session) else {
                let providers = session.items.map(\.itemProvider)
                Task {
                    var files: [(name: String, data: Data?)] = []
                    for provider in providers { if let file = await Self.picture(provider) { files.append(file) } }
                    await model.importPictures(files, at: point)
                }
                return
            }
            _ = session.loadObjects(ofClass: NSString.self) { [weak self] texts in
                guard let self, let item = (texts.first as? String).flatMap({ DocumentModel.draggedItem($0) }) else { return }
                Task { await self.model.insert(item, at: point) }
            }
        }
    }

    private extension CanvasView {
        /// Nil for something that is not a picture.
        static func picture(_ provider: NSItemProvider) async -> (name: String, data: Data?)? {
            let types = provider.registeredTypeIdentifiers.compactMap { UTType($0) }.filter { $0.conforms(to: .image) }
            guard let type = types.first(where: { $0 == .svg }) ?? types.first else { return nil }
            let data = await withCheckedContinuation { continuation in
                _ = provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in continuation.resume(returning: data) }
            }
            let name = provider.suggestedName ?? "Picture", ending = type.preferredFilenameExtension ?? ""
            return (name.lowercased().hasSuffix("." + ending) || ending.isEmpty ? name : name + "." + ending, data)
        }
    }

    /// The menu of an object: a right click, or a long press.
    extension CanvasView: UIContextMenuInteractionDelegate {
        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint,
        ) -> UIContextMenuConfiguration? {
            guard interaction.view != nil, model.tool == .select, textView == nil, selectObject(at: location) else { return nil }
            model.cancelDrag()
            return UIContextMenuConfiguration(actionProvider: { [weak self] _ in self?.objectMenu() })
        }

        /// Selects what is under the finger unless it is selected already. False if nothing is there.
        private func selectObject(at point: CGPoint) -> Bool {
            guard let object = model.object(at: point, unit: unit, reach: 10) else { return false }
            if !model.selection.contains(object.id) { model.select(model.page.expanded([object.id])) }
            return true
        }

        func objectMenu() -> UIMenu {
            func action(_ action: ObjectAction, _ title: String? = nil, isOn: Bool = false) -> UIAction {
                var attributes: UIMenuElement.Attributes = action == .delete ? .destructive : []
                if !model.canPerform(action) { attributes.insert(.disabled) }
                let image = title == nil ? UIImage(systemName: action.symbol) : nil
                return UIAction(title: title ?? action.title, image: image, attributes: attributes, state: isOn ? .on : .off) { [weak self] _ in
                    self?.model.perform(action)
                }
            }
            func section(_ items: [UIMenuElement]) -> UIMenu { UIMenu(options: .displayInline, children: items) }
            let layers = model.layerChoices.map { action(.moveToLayer($0.layer.id), $0.layer.name, isOn: $0.isOn) }
            let move = UIMenu(title: "Move to Layer", image: UIImage(systemName: "square.3.layers.3d"), children: layers + [section([action(.moveToNewLayer)])])
            return UIMenu(children: [
                section(ObjectAction.editing.map { action($0) }), section(ObjectAction.grouping.map { action($0) } + [move]),
                section(ObjectAction.format.map { action($0) }), section(ObjectAction.order.map { action($0) }),
                section(ObjectAction.output.map { action($0) }),
            ])
        }
    }
#endif

import DevDrawCore
import DevStyleKit
import SwiftUI
import UniformTypeIdentifiers

/// The layers of the page, foremost first. It is below the inspector or floats on its own.
struct LayersPanel: View {
    @Environment(\.dsTheme) private var theme
    @Bindable var model: DocumentModel
    @State private var renamed: String?
    @State private var name = ""
    @State private var asksToDelete = false
    @State private var listHeight: CGFloat = 0
    /// The row that a dragged layer would go above.
    @State private var dropPlace: Int?
    @FocusState private var isNaming: Bool
    #if os(iOS)
        /// Lets taps add to the picked layers, for a screen without a Shift key.
        @State private var picksSeveral = false
    #endif

    private var layers: [DrawingLayer] { model.page.allLayers }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(spacing: 1) { ForEach(layers.reversed(), content: row) }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
                    .overlay(alignment: .top) { dropLine }
                    .onDrop(of: [.layer], delegate: LayerDrop(model: model, height: listHeight, place: $dropPlace))
                    .padding(6)
            }
            theme.color("border").frame(height: 1)
            buttons
        }
        .foregroundStyle(theme.color("fg"))
        .background(theme.color("panel"))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("layers-panel")
        .confirmationDialog(deleteQuestion, isPresented: $asksToDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive, action: model.deleteLayers)
            Button("Cancel", role: .cancel) {}
        } message: { Text("Lines attached to their shapes go too. You can undo this.") }
    }

    private var header: some View {
        HStack(spacing: 4) {
            Text("Layers").font(.headline)
            Spacer()
            let isFloating = model.layersPlace == .floating
            icon(isFloating ? "Put Layers in the Sidebar" : "Layers in a Separate Window", isFloating ? "sidebar.trailing" : "macwindow.on.rectangle") {
                model.perform(.floatLayers)
            }
            icon("Close Layers", "xmark") { model.perform(.showLayers) }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 2)
    }

    private var buttons: some View {
        HStack(spacing: 4) {
            icon("New Layer", "plus", action: model.addLayer)
            icon("Move Layer Up", "chevron.up") { model.moveLayer(forward: true) }.disabled(model.activeLayer.id == layers.last?.id)
            icon("Move Layer Down", "chevron.down") { model.moveLayer(forward: false) }.disabled(model.activeLayer.id == layers.first?.id)
            #if os(iOS)
                icon("Select Several Layers", picksSeveral ? "checklist.checked" : "checklist") { picksSeveral.toggle() }
            #endif
            Spacer()
            icon("Merge Layers", "square.3.layers.3d.down.right", action: model.mergeLayers).disabled(!model.page.canMergeLayers(model.selectedLayers))
            icon("Delete Layer", "trash", action: delete).disabled(!model.page.canRemoveLayers(model.selectedLayers))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private func icon(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: action).labelStyle(.iconOnly).buttonStyle(.borderless).frame(minWidth: Self.size, minHeight: Self.size)
            .help(title)
    }

    #if os(macOS)
        private static let size: CGFloat = 22
    #else
        private static let size: CGFloat = 36
    #endif

    // MARK: Rows

    /// Shows where a dragged layer would go.
    @ViewBuilder private var dropLine: some View {
        if let dropPlace, !layers.isEmpty {
            Capsule().fill(theme.color("accent")).frame(height: 3).offset(y: listHeight * Double(dropPlace) / Double(layers.count) - 1.5)
                .allowsHitTesting(false)
        }
    }

    /// While objects are selected, the layers they are on are filled in, and the layers picked in the list have an outline.
    private func row(_ layer: DrawingLayer) -> some View {
        let isActive = layer.id == model.activeLayer.id, isPicked = model.selectedLayers.contains(layer.id)
        let used = model.layersOfSelection, isFilled = used.isEmpty ? isPicked : used.contains(layer.id)
        let count = model.page.objects(onLayers: [layer.id]).count, counted = count == 1 ? "1 object" : "\(count) objects"
        return HStack(spacing: 2) {
            toggle(layer, \.isHidden, layer.isHidden ? "Show Layer" : "Hide Layer", layer.isHidden ? "eye.slash" : "eye", isDim: layer.isHidden)
            toggle(layer, \.isLocked, layer.isLocked ? "Unlock Layer" : "Lock Layer", layer.isLocked ? "lock.fill" : "lock.open", isDim: !layer.isLocked)
            toggle(
                layer, \.isPrinted, layer.isPrinted ? "Print and Export: Yes" : "Print and Export: No", layer.isPrinted ? "printer.fill" : "printer",
                isDim: !layer.isPrinted,
            )
            if renamed == layer.id {
                TextField("Layer name", text: $name).labelsHidden().focused($isNaming).onSubmit(finishNaming)
                    .onChange(of: isNaming) { if !isNaming { finishNaming() } }
            } else {
                Text(layer.name).fontWeight(isActive ? .semibold : .regular).lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                    .onTapGesture(count: 2) { startNaming(layer) }
                    .simultaneousGesture(TapGesture().onEnded { pick(layer) })
                    .help("\(layer.name). Double-click to rename, or drag to change the order. New objects go to the layer with the pencil.")
                    .accessibilityAddTraits(isFilled ? [.isButton, .isSelected] : .isButton)
            }
            Text(count, format: .number).font(.callout).monospacedDigit().foregroundStyle(theme.color("muted")).padding(.horizontal, 4)
                .help(used.contains(layer.id) ? "\(counted), some of them selected" : counted).accessibilityLabel(counted)
                .accessibilityIdentifier("layer-count")
            if isActive { Image(systemName: "pencil").foregroundStyle(theme.color("accent")).help("New objects go to this layer") }
        }
        .padding(.horizontal, 6)
        .frame(minHeight: Self.size + 6)
        .background(isFilled ? theme.color("accent").opacity(isActive || !used.isEmpty ? 0.22 : 0.12) : .clear, in: .rect(cornerRadius: 6))
        .overlay { if !used.isEmpty, isPicked { RoundedRectangle(cornerRadius: 6).strokeBorder(theme.color("accent").opacity(0.5)) } }
        .contentShape(.rect)
        .onDrag {
            LayerDrag.current = LayerDrag(model: ObjectIdentifier(model), layer: layer.id)
            return NSItemProvider(item: Data() as NSData, typeIdentifier: UTType.layer.identifier)
        }
        .contextMenu {
            Button("Rename…") { startNaming(layer) }
            Button("Move Selection Here") { model.perform(.object(.moveToLayer(layer.id))) }.disabled(!model.canPerform(.moveToLayer(layer.id)))
        }
    }

    private func toggle(
        _ layer: DrawingLayer, _ part: WritableKeyPath<DrawingLayer, Bool>, _ title: String, _ symbol: String, isDim: Bool,
    ) -> some View {
        icon(title, symbol) { model.toggleLayer(layer, part) }
            .foregroundStyle(theme.color(isDim ? "muted" : "fg"))
            .accessibilityLabel("\(title), \(layer.name)")
    }

    private func pick(_ layer: DrawingLayer) {
        #if os(macOS)
            let flags = NSEvent.modifierFlags
            model.pickLayer(layer.id, adds: flags.contains(.command), extends: flags.contains(.shift))
        #else
            model.pickLayer(layer.id, adds: picksSeveral)
        #endif
    }

    private func startNaming(_ layer: DrawingLayer) {
        name = layer.name
        renamed = layer.id
        isNaming = true
    }

    private func finishNaming() {
        guard let id = renamed else { return }
        renamed = nil
        model.renameLayer(id, to: name)
    }

    // MARK: Deleting

    private var objectCount: Int { model.page.objects(onLayers: model.selectedLayers).count }

    private var deleteQuestion: String {
        let names = layers.filter { model.selectedLayers.contains($0.id) }.map { "“\($0.name)”" }.joined(separator: ", ")
        return "Delete \(names) and \(objectCount == 1 ? "the object" : "the \(objectCount) objects") on \(model.selectedLayers.count == 1 ? "it" : "them")?"
    }

    private func delete() { if objectCount > 0 { asksToDelete = true } else { model.deleteLayers() } }
}

extension UTType {
    /// A layer that is dragged within its list. No other app understands it.
    static let layer = UTType(exportedAs: "com.jsglazer.dev-draw.layer")
}

/// The layer that is being dragged. A drag that ends elsewhere is never reported, so it also says from which drawing it is.
@MainActor
private struct LayerDrag {
    static var current: LayerDrag?
    let model: ObjectIdentifier
    let layer: String
}

private struct LayerDrop: DropDelegate {
    let model: DocumentModel
    let height: CGFloat
    @Binding var place: Int?

    private var layer: String? {
        guard let drag = LayerDrag.current, drag.model == ObjectIdentifier(model),
              model.page.allLayers.contains(where: { $0.id == drag.layer }) else { return nil }
        return drag.layer
    }

    private func place(_ info: DropInfo) -> Int {
        let count = model.page.allLayers.count
        return height > 0 ? min(count, max(0, Int((info.location.y / height * Double(count)).rounded()))) : 0
    }

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.layer]) && layer != nil }
    func dropEntered(info: DropInfo) { place = place(info) }
    func dropExited(info _: DropInfo) { place = nil }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        place = place(info)
        return DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        defer { (place, LayerDrag.current) = (nil, nil) }
        guard let layer else { return false }
        model.moveLayer(layer, above: place(info))
        return true
    }
}

#if os(iOS)
    /// The list of layers on top of the page, on a device where an app has one window. It is moved by dragging its edge.
    struct FloatingLayers: View {
        @Environment(\.dsTheme) private var theme
        let model: DocumentModel
        @State private var place = CGSize.zero
        @GestureState private var offset = CGSize.zero

        var body: some View {
            VStack(spacing: 0) {
                Capsule().fill(theme.color("muted")).frame(width: 40, height: 5).padding(.vertical, 8).frame(maxWidth: .infinity)
                    .background(theme.color("panel"))
                    .contentShape(.rect)
                    .gesture(
                        DragGesture(coordinateSpace: .global).updating($offset) { value, offset, _ in offset = value.translation }.onEnded { value in
                            place = CGSize(width: place.width + value.translation.width, height: place.height + value.translation.height)
                        },
                    )
                    .accessibilityLabel("Move Layers")
                LayersPanel(model: model)
            }
            .frame(width: 300, height: 320)
            .clipShape(.rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).stroke(theme.color("border")) }
            .shadow(radius: 8)
            .offset(x: place.width + offset.width, y: place.height + offset.height)
            .padding(20)
        }
    }
#endif

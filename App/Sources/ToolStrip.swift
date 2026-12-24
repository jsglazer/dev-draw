import DevDrawCore
import DevStyleKit
import SwiftUI

/// The row of drawing tools above the page.
struct ToolStrip: View {
    @Environment(\.dsTheme) private var theme
    @Bindable var model: DocumentModel

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 2) {
                tool(.select, "cursorarrow")
                tool(.nodes, "point.topleft.down.to.point.bottomright.curvepath")
                #if os(iOS)
                    button("Select Several", isOn: model.selectsSeveral, action: toggleSelectsSeveral) { Image(systemName: "checklist") }
                #endif
                divider
                // The polygon and the freehand line come later in the strip, with pictures of their own.
                ForEach(AppCommand.shapeTools.filter { $0 != .polygon && $0 != .freeform }, id: \.self) { tool in
                    button(.tool(tool), isOn: model.tool == tool) { ShapeIcon(tool: tool).stroke(lineWidth: 1.5).frame(width: 20, height: 15) }
                }
                tool(.shape(.text), "textformat")
                divider
                tool(.line, "line.diagonal")
                tool(.arrow, "line.diagonal.arrow")
                tool(.polygon, "skew")
                tool(.freeform, "scribble")
                divider
                Menu {
                    ForEach([ObjectAction.editing, ObjectAction.format, ObjectAction.grouping, ObjectAction.order, ObjectAction.alignment,
                             ObjectAction.output],
                            id: \.self)
                    { actions in
                        Section { ForEach(actions, id: \.self, content: item) }
                    }
                    Section { layerMenu }
                } label: {
                    Image(systemName: "square.on.square").frame(width: Self.size, height: Self.size)
                }
                .menuIndicator(.hidden)
                .buttonStyle(.plain)
                .modifier(ButtonFeedback())
                .help("Edit and Arrange")
                .accessibilityLabel("Arrange")
                button(ObjectAction.delete.title, isOn: false) { model.perform(.delete) } icon: { Image(systemName: ObjectAction.delete.symbol) }
                    .disabled(model.selection.isEmpty)
                divider
                button(.importPictures, isOn: false) { Image(systemName: "photo.badge.arrow.down") }
                button(.look, isOn: false) { Image(systemName: "paintpalette") }
                button(.toggleGrid, isOn: model.preferences.usesGrid) { Image(systemName: "grid") }
            }
            .padding(.horizontal, 8)
        }
        .scrollIndicators(.never)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .padding(.vertical, 4)
        .foregroundStyle(theme.color("fg"))
        .background(theme.color("panel"))
        .overlay(alignment: .bottom) { theme.color("border").frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tool-strip")
    }

    #if os(macOS)
        private static let size: CGFloat = 28
    #else
        private static let size: CGFloat = 42
        private func toggleSelectsSeveral() {
            model.tool = .select
            model.selectsSeveral.toggle()
        }
    #endif

    private var divider: some View { theme.color("border").frame(width: 1, height: 20).padding(.horizontal, 6) }

    private func item(_ action: ObjectAction) -> some View {
        Button(action.title, systemImage: action.symbol, role: action == .delete ? .destructive : nil) { model.perform(action) }
            .disabled(!model.canPerform(action))
    }

    private var layerMenu: some View {
        Menu("Move to Layer", systemImage: ObjectAction.moveToLayer("").symbol) {
            ForEach(model.layerChoices, id: \.layer.id) { layer, isOn in
                Button { model.perform(.moveToLayer(layer.id)) } label: { if isOn { Label(layer.name, systemImage: "checkmark") } else { Text(layer.name) } }
                    .disabled(!model.canPerform(.moveToLayer(layer.id)))
            }
            Divider()
            item(.moveToNewLayer)
        }
    }

    private func tool(_ tool: CanvasTool, _ symbol: String) -> some View {
        button(.tool(tool), isOn: model.tool == tool && !(tool == .select && model.selectsSeveral)) { Image(systemName: symbol) }
    }

    private func button(_ command: AppCommand, isOn: Bool, @ViewBuilder icon: () -> some View) -> some View {
        button(command.entry?.title ?? "", help: command.help, isOn: isOn, action: { model.perform(command) }, icon: icon)
    }

    private func button(
        _ name: String, help: String? = nil, isOn: Bool, action: @escaping () -> Void, @ViewBuilder icon: () -> some View,
    ) -> some View {
        Button(action: action) {
            icon()
                .frame(width: Self.size, height: Self.size)
                .foregroundStyle(isOn ? theme.color("accent") : theme.color("fg"))
                .background(isOn ? theme.color("accent").opacity(0.18) : .clear, in: .rect(cornerRadius: 6))
        }
        .buttonStyle(IconButtonStyle())
        .help(help ?? name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A small picture of a shape, made from the outline it has on the page.
private struct ShapeIcon: Shape {
    let tool: CanvasTool

    func path(in rect: CGRect) -> Path {
        let kind: ShapeKind = if case let .shape(kind) = tool { kind } else { .rectangle }
        var shape = DrawingShape(id: "", kind: kind, x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
        if tool == .roundedRectangle { shape.radius = 5 }
        return Path(shape.outline)
    }
}

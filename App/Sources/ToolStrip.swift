import DevDrawCore
import DevStyleKit
import SwiftUI

/// The row of drawing tools above the page.
struct ToolStrip: View {
    @Environment(\.dsTheme) private var theme
    @Bindable var model: DocumentModel

    private static let shapes: [(CanvasTool, String)] = [
        (.shape(.rectangle), "Rectangle"), (.roundedRectangle, "Rounded Rectangle"), (.shape(.ellipse), "Ellipse"), (.shape(.diamond), "Diamond"),
        (.shape(.triangle), "Triangle"), (.shape(.parallelogram), "Parallelogram"), (.shape(.cylinder), "Cylinder"),
    ]

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 2) {
                tool(.select, "Select", "cursorarrow")
                tool(.nodes, "Edit Nodes", "point.topleft.down.to.point.bottomright.curvepath")
                #if os(iOS)
                    button("Select Several", isOn: model.selectsSeveral, action: toggleSelectsSeveral) { Image(systemName: "checklist") }
                #endif
                divider
                ForEach(Self.shapes, id: \.0) { tool, name in
                    button(name, isOn: model.tool == tool) { model.tool = tool } icon: { ShapeIcon(tool: tool).stroke(lineWidth: 1.5).frame(
                        width: 20,
                        height: 15,
                    ) }
                }
                tool(.shape(.text), "Text", "textformat")
                divider
                tool(.line, "Line", "line.diagonal")
                tool(.arrow, "Arrow", "line.diagonal.arrow")
                tool(.polygon, "Polygon", "skew")
                tool(.freeform, "Draw Freehand", "scribble")
                divider
                Menu {
                    ForEach([ObjectAction.editing, ObjectAction.format, ObjectAction.grouping, ObjectAction.order, ObjectAction.alignment],
                            id: \.self)
                    { actions in
                        Section { ForEach(actions, id: \.self, content: item) }
                    }
                } label: {
                    Image(systemName: "square.on.square").frame(width: Self.size, height: Self.size)
                }
                .menuIndicator(.hidden)
                .buttonStyle(.plain)
                .help("Arrange")
                .accessibilityLabel("Arrange")
                button(ObjectAction.delete.title, isOn: false) { model.perform(.delete) } icon: { Image(systemName: ObjectAction.delete.symbol) }
                    .disabled(model.selection.isEmpty)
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

    private func tool(_ tool: CanvasTool, _ name: String, _ symbol: String) -> some View {
        button(name, isOn: model.tool == tool && !(tool == .select && model.selectsSeveral)) {
            model.tool = tool
            model.selectsSeveral = false
        } icon: { Image(systemName: symbol) }
    }

    private func button(_ name: String, isOn: Bool, action: @escaping () -> Void, @ViewBuilder icon: () -> some View) -> some View {
        Button(action: action) {
            icon()
                .frame(width: Self.size, height: Self.size)
                .foregroundStyle(isOn ? theme.color("accent") : theme.color("fg"))
                .background(isOn ? theme.color("accent").opacity(0.18) : .clear, in: .rect(cornerRadius: 6))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(name)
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

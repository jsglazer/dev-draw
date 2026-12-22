import DevDrawCore
import DevStyleKit
import SwiftUI

/// The panel beside the page: the looks of what is selected, or the linked data.
struct InspectorPanel: View {
    @Environment(\.dsTheme) private var theme
    @Bindable var model: DocumentModel

    var body: some View {
        VStack(spacing: 0) {
            Picker("Panel", selection: $model.inspectorTab) {
                Text("Style").tag(InspectorTab.style)
                Text("Data").tag(InspectorTab.data)
                Text("Library").tag(InspectorTab.library)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding([.horizontal, .top], 12)
            switch model.inspectorTab {
            case .style: Inspector(model: model)
            case .data: DataPanel(model: model, canEdit: true)
            case .library: LibraryPanel(model: model)
            }
            if model.layersPlace == .sidebar {
                theme.color("border").frame(height: 1)
                LayersPanel(model: model).frame(height: 240)
            }
        }
        .background(theme.color("panel"))
    }
}

/// The looks of what is selected. With several objects it shows the values of the one in front and changes all of them.
struct Inspector: View {
    @Environment(\.dsTheme) private var theme
    @Bindable var model: DocumentModel

    private var objects: [DrawingObject] { model.page.objects.filter { model.selection.contains($0.id) } }

    var body: some View {
        Form {
            if objects.count == 1, let object = objects.last { ObjectSection(model: model, object: object).id(object.id) }
            if let shape = last(shapes) { shapeSections(shape) }
            if let picture = model.selectedPicture, !picture.fields.isEmpty { PictureDataSection(model: model, picture: picture) }
            if let connector = last(connectors) { connectorSection(connector) }
            if let object = objects.last { textSection(object) }
            if let shape = last(shapes), objects.count == 1 { frameSection(shape) }
            pageSection
            canvasSection
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(theme.color("panel"))
        .accessibilityIdentifier("inspector")
    }

    private var shapes: [DrawingShape] { objects.compactMap { if case let .shape(shape) = $0 { shape } else { nil } } }
    private var connectors: [Connector] { objects.compactMap { if case let .connector(connector) = $0 { connector } else { nil } } }
    private func last<Item>(_ items: [Item]) -> Item? { items.last }

    // MARK: Changing

    private func change(_ name: String, _ change: (inout DrawingObject) -> Void) { model.perform(model.page.changing(model.selection, change), name: name) }

    private func shapeValue<Value>(_ name: String, _ value: Value, _ path: WritableKeyPath<DrawingShape, Value>) -> Binding<Value> {
        Binding { value } set: { new in
            change(name) { object in
                guard case var .shape(shape) = object else { return }
                shape[keyPath: path] = new
                object = .shape(shape)
            }
        }
    }

    private func connectorValue<Value>(_ name: String, _ value: Value, _ path: WritableKeyPath<Connector, Value>) -> Binding<Value> {
        Binding { value } set: { new in
            change(name) { object in
                guard case var .connector(connector) = object else { return }
                connector[keyPath: path] = new
                object = .connector(connector)
            }
        }
    }

    private func value<Value>(_ name: String, _ value: Value, _ path: WritableKeyPath<DrawingObject, Value>) -> Binding<Value> {
        Binding { value } set: { new in change(name) { $0[keyPath: path] = new } }
    }

    // MARK: Sections

    private func shapeSections(_ shape: DrawingShape) -> some View {
        Section("Shape") {
            PaintRow(name: "Fill", paint: shapeValue("fill", shape.fill, \.fill), fallback: RGBA(red: 0.89, green: 0.94, blue: 1))
            strokeRows(shape.stroke)
            if shape.kind == .rectangle { NumberRow(name: "Corner radius", value: shapeValue("radius", shape.radius, \.radius), range: 0 ... 10000) }
            if shape.kind == .path {
                Toggle("Closed", isOn: shapeValue("closed", shape.isClosed, \.isClosed))
                Toggle("Smooth", isOn: shapeValue("smooth", shape.isSmooth, \.isSmooth))
            }
        }
    }

    private func connectorSection(_ connector: Connector) -> some View {
        Section("Line") {
            if shapes.isEmpty { strokeRows(connector.stroke) }
            Picker("Route", selection: connectorValue("route", connector.routing, \.routing)) {
                Text("Straight").tag(Routing.straight)
                Text("Right Angles").tag(Routing.elbow)
                Text("Curved").tag(Routing.curved)
            }
            Toggle("Arrow at start", isOn: arrow("start arrow", connector.startArrow, \.startArrow))
            Toggle("Arrow at end", isOn: arrow("end arrow", connector.endArrow, \.endArrow))
            Picker("Jumps", selection: connectorValue("jumps", connector.jumps, \.jumps)) {
                Text("None").tag(LineJump.none)
                Text("Arc").tag(LineJump.arc)
                Text("Gap").tag(LineJump.gap)
            }
            if !connector.points.isEmpty { Button("Remove Bends") { change("bends") { object in
                guard case var .connector(connector) = object else { return }
                connector.points = []
                object = .connector(connector)
            } }.help("Remove Bends") }
        }
    }

    private func arrow(_ name: String, _ current: Arrowhead, _ path: WritableKeyPath<Connector, Arrowhead>) -> Binding<Bool> {
        let head = connectorValue(name, current, path)
        return Binding { head.wrappedValue == .arrow } set: { head.wrappedValue = $0 ? .arrow : .none }
    }

    @ViewBuilder private func strokeRows(_ stroke: Stroke) -> some View {
        PaintRow(name: "Line", paint: value("stroke", stroke.color, \.stroke.color), fallback: RGBA(red: 0.35, green: 0.4, blue: 0.47))
        NumberRow(name: "Line width", value: value("stroke width", stroke.width, \.stroke.width), range: 0 ... 1000, step: 0.5)
        Picker("Dash", selection: value("dash", stroke.dash, \.stroke.dash)) {
            ForEach(Dash.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
        }
    }

    private func textSection(_ object: DrawingObject) -> some View {
        Section("Text") {
            let style = object.label.style
            FontPicker(font: value("font", style.font, \.label.style.font))
            NumberRow(name: "Size", value: value("font size", style.size, \.label.style.size), range: 1 ... 1000)
            ColorRow(name: "Colour", color: value("text colour", style.color, \.label.style.color))
            Picker("Align", selection: value("align", style.alignment, \.label.style.alignment)) {
                Label("Left", systemImage: "text.alignleft").tag(HorizontalAlignment.left)
                Label("Centre", systemImage: "text.aligncenter").tag(HorizontalAlignment.center)
                Label("Right", systemImage: "text.alignright").tag(HorizontalAlignment.right)
            }
            .pickerStyle(.segmented)
            .labelStyle(.iconOnly)
            .help("Align text left, centre or right")
            if let shape = shapes.last {
                Picker("Position", selection: shapeValue("vertical align", shape.verticalAlignment, \.verticalAlignment)) {
                    Label("Top", systemImage: "align.vertical.top").tag(VerticalAlignment.top)
                    Label("Middle", systemImage: "align.vertical.center").tag(VerticalAlignment.middle)
                    Label("Bottom", systemImage: "align.vertical.bottom").tag(VerticalAlignment.bottom)
                }
                .pickerStyle(.segmented)
                .labelStyle(.iconOnly)
                .help("Put text at the top, middle or bottom")
                NumberRow(name: "Padding", value: shapeValue("padding", shape.padding, \.padding), range: 0 ... 10000)
            }
        }
    }

    private func frameSection(_ shape: DrawingShape) -> some View {
        let unit = model.preferences.unit
        return Section("Position and size") {
            LengthRow(name: "X", value: shapeValue("x", shape.x, \.x), range: -100_000 ... 100_000, unit: unit)
            LengthRow(name: "Y", value: shapeValue("y", shape.y, \.y), range: -100_000 ... 100_000, unit: unit)
            LengthRow(name: "Width", value: shapeValue("width", shape.width, \.width), range: 1 ... 100_000, unit: unit)
            LengthRow(name: "Height", value: shapeValue("height", shape.height, \.height), range: 1 ... 100_000, unit: unit)
            NumberRow(name: "Angle", value: shapeValue("angle", shape.rotation, \.rotation), range: -360 ... 360)
        }
    }

    private var pageSection: some View {
        Section("Page") {
            PaperRows(
                paper: Binding { model.page.paper } set: { model.perform([.setPaper($0, page: model.page.id)], name: "paper") }, unit: model.preferences.unit,
            )
            UnitPicker(preferences: model.preferences) { model.note("Units: \($0.rawValue.capitalized)") }
        }
    }

    private var canvasSection: some View {
        let preferences = model.preferences
        return Section("Canvas") {
            Toggle("Grid", isOn: Binding { preferences.usesGrid } set: { if $0 != preferences.usesGrid { model.perform(.toggleGrid) } })
            Toggle("Snap to shapes", isOn: Binding { preferences.snapsToShapes } set: {
                preferences.snapsToShapes = $0
                model.note($0 ? "Snap to Shapes" : "Do Not Snap to Shapes")
            })
            MergeToggle(preferences: preferences) { model.note($0 ? "Merge New Shapes" : "Do Not Merge New Shapes") }
            #if os(macOS)
                Text("Hold ⌘ while dragging to place freely, and ⇧ to keep proportions or directions.").font(.callout).foregroundStyle(theme.color("muted"))
            #endif
        }
    }
}

/// The name of a single object and what it measures.
private struct ObjectSection: View {
    let model: DocumentModel
    let object: DrawingObject
    @State private var name: String
    @FocusState private var isNaming: Bool

    init(model: DocumentModel, object: DrawingObject) {
        self.model = model
        self.object = object
        _name = State(initialValue: object.name ?? "")
    }

    var body: some View {
        Section("Object") {
            TextField("Name", text: $name, prompt: Text(object.kindName)).focused($isNaming).onSubmit(finish)
                .onChange(of: isNaming) { if !isNaming { finish() } }
                .onChange(of: object.name) { name = object.name ?? "" }
                // Clicking the page closes this section before the field loses the focus.
                .onDisappear(perform: finish)
                .help("What the status bar calls it. It is not drawn.")
                .accessibilityIdentifier("object-name")
            if let measure = model.page.measurement(of: object) {
                let unit = model.preferences.unit
                LabeledContent(measure.area == nil ? "Length" : "Perimeter", value: unit.text(length: measure.length)).textSelection(.enabled)
                if let area = measure.area { LabeledContent("Area", value: unit.text(area: area)).textSelection(.enabled) }
            }
        }
    }

    private func finish() { if name != object.name ?? "" { model.rename(object.id, to: name) } }
}

struct ColorRow: View {
    let name: String
    @Binding var color: RGBA
    @Environment(\.self) private var environment

    var body: some View {
        ColorPicker(name, selection: Binding {
            Color(.sRGB, red: color.red, green: color.green, blue: color.blue, opacity: color.alpha)
        } set: { new in
            let parts = new.resolve(in: environment)
            color = RGBA(red: Double(parts.red), green: Double(parts.green), blue: Double(parts.blue), alpha: Double(parts.opacity))
        }, supportsOpacity: true)
    }
}

/// A colour that can be switched off.
struct PaintRow: View {
    let name: String
    @Binding var paint: RGBA?
    /// Used when it is switched on again.
    let fallback: RGBA

    var body: some View {
        Toggle(name, isOn: Binding { paint != nil } set: { paint = $0 ? fallback : nil })
        if let color = paint { ColorRow(name: "\(name) colour", color: Binding { color } set: { paint = $0 }) }
    }
}

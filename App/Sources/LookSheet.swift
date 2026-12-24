import DevDrawCore
import DevStyleKit
import SwiftUI

/// Chooses what new objects look like. Those that are there already stay as they are.
struct LookSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dsTheme) private var theme
    @Bindable var preferences: CanvasPreferences

    var body: some View {
        #if os(macOS)
            VStack(spacing: 0) {
                form
                HStack {
                    Button("Standard") { preferences.look = .standard }.help("Go back to the standard looks").disabled(preferences.look == .standard)
                    Spacer()
                    Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                }
                .padding([.horizontal, .bottom], 20)
                .pushButtons()
            }
            .frame(width: 400)
            .frame(minHeight: 460)
        #else
            NavigationStack {
                form
                    .navigationTitle("Look of New Objects")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Standard") { preferences.look = .standard } }
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                    }
            }
        #endif
    }

    private var form: some View {
        Form {
            Section {
                PaintRow(name: "Fill", paint: $preferences.look.fill, fallback: DrawingLook.standard.fill ?? .black)
                if preferences.look.fill != nil { OpacityRow(name: "Fill opacity", color: $preferences.look.fill) }
            } header: { Text("Background") }
            Section("Line") {
                PaintRow(name: "Line", paint: $preferences.look.stroke.color, fallback: DrawingLook.standard.stroke.color ?? .black)
                if preferences.look.stroke.color != nil { OpacityRow(name: "Line opacity", color: $preferences.look.stroke.color) }
                NumberRow(name: "Thickness", value: $preferences.look.stroke.width, range: 0 ... 1000, step: 0.5)
                Picker("Style", selection: $preferences.look.stroke.dash) {
                    ForEach(Dash.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
            }
            Section {
                ColorRow(name: "Text colour", color: $preferences.look.textColor)
                OpacityRow(
                    name: "Text opacity",
                    color: Binding { preferences.look.textColor } set: { if let color = $0 { preferences.look.textColor = color } },
                )
            } header: { Text("Text") } footer: {
                Text("For everything you draw from now on, on this device.").font(.callout).foregroundStyle(theme.color("muted"))
            }
        }
        .formStyle(.grouped).pushButtons()
    }
}

private struct OpacityRow: View {
    let name: String
    @Binding var color: RGBA?

    var body: some View {
        LabeledContent(name) {
            HStack {
                Slider(value: Binding { color?.alpha ?? 1 } set: { color?.alpha = $0 }, in: 0 ... 1) { Text(name) }.labelsHidden()
                Text(color?.alpha ?? 1, format: .percent.precision(.fractionLength(0))).monospacedDigit().frame(width: 44, alignment: .trailing)
            }
        }
    }
}

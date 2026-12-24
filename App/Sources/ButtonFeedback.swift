import DevStyleKit
import SwiftUI

/// Lights up a button under the pointer, and flashes it when it is clicked. A quick click is over before it could be seen, so the flash lasts a little longer.
struct ButtonFeedback: ViewModifier {
    @Environment(\.dsTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled
    var isPressed = false
    /// Flashes whenever this changes.
    var clicks = 0
    @State private var isHovered = false
    @State private var isLit = false
    /// Counts the flashes, so that the end of one does not cut off the next.
    @State private var flash = 0

    func body(content: Content) -> some View {
        content
            .overlay { RoundedRectangle(cornerRadius: 6).fill(theme.color("fg").opacity(strength)).allowsHitTesting(false) }
            .onHover { isHovered = $0 }
            .onChange(of: isPressed) { if isPressed { light() } else { fade() } }
            .onChange(of: clicks) { light(); fade() }
    }

    private var strength: Double { isLit ? 0.35 : isHovered && isEnabled ? 0.12 : 0 }

    private func light() {
        flash += 1
        isLit = true
    }

    private func fade() {
        let ended = flash
        Task {
            try? await Task.sleep(for: .milliseconds(120))
            if ended == flash { withAnimation(.easeOut(duration: 0.25)) { isLit = false } }
        }
    }
}

/// A button without a border, such as an icon in a panel.
struct IconButtonStyle: ButtonStyle {
    /// The least width and height.
    var size: CGFloat = 0

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, size: size) }

    private struct Face: View {
        @Environment(\.isEnabled) private var isEnabled
        let configuration: Configuration
        let size: CGFloat

        var body: some View {
            configuration.label
                .frame(minWidth: size, minHeight: size)
                .contentShape(.rect)
                .opacity(isEnabled ? 1 : 0.35)
                .modifier(ButtonFeedback(isPressed: configuration.isPressed))
        }
    }
}

extension ButtonStyle where Self == IconButtonStyle {
    /// For small icons in a panel.
    static var panelIcon: IconButtonStyle {
        #if os(macOS)
            IconButtonStyle(size: 24)
        #else
            IconButtonStyle(size: 36)
        #endif
    }
}

#if os(macOS)
    /// The standard button of the system, which by itself does not react to the pointer.
    private struct PushButtonStyle: PrimitiveButtonStyle {
        func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

        private struct Face: View {
            let configuration: Configuration
            @State private var clicks = 0

            var body: some View {
                Button(role: configuration.role) {
                    clicks += 1
                    configuration.trigger()
                } label: { configuration.label }
                    .buttonStyle(.automatic)
                    .modifier(ButtonFeedback(clicks: clicks))
            }
        }
    }
#endif

extension View {
    /// Makes the standard buttons in this view react to the pointer and to clicks. Those of iPad and iPhone do so by themselves.
    func pushButtons() -> some View {
        #if os(macOS)
            buttonStyle(PushButtonStyle())
        #else
            self
        #endif
    }
}

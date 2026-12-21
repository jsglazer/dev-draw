import DevDrawCore
import DevStyleKit
import SwiftUI

/// The line at the bottom of the window: the last command, the layer in use and the version of the app.
struct StatusBar: View {
    @Environment(\.dsTheme) private var theme
    let model: DocumentModel

    static let version = "DevDraw " + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")

    var body: some View {
        HStack(spacing: 16) {
            Text(model.lastCommand.isEmpty ? "Ready" : model.lastCommand).lineLimit(1).help("The last command").accessibilityIdentifier("last-command")
            Spacer()
            if model.page.layers.count > 1 { Text("Layer: \(model.activeLayer.name)").lineLimit(1).help("New objects go to this layer") }
            Text(Self.version).monospacedDigit().help("Version").accessibilityIdentifier("version")
        }
        .font(.callout)
        .foregroundStyle(theme.color("muted"))
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .background(theme.color("panel"))
        .overlay(alignment: .top) { theme.color("border").frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("status-bar")
    }
}

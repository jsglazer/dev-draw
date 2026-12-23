import DevDrawCore
import DevStyleKit
import SwiftUI

/// The strip at the bottom of the window. Left are the commands so far, and right what is selected and the version of the app.
struct StatusBar: View {
    @Environment(\.dsTheme) private var theme
    let model: DocumentModel

    static let version = "DevDraw " + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
    // Three lines of text, which is larger on iPad.
    #if os(macOS)
        private static let height: CGFloat = 58
    #else
        private static let height: CGFloat = 76
    #endif

    var body: some View {
        HStack(spacing: 0) {
            commands.frame(maxWidth: .infinity)
            theme.color("border").frame(width: 1)
            details.frame(maxWidth: .infinity)
        }
        .font(.callout)
        .foregroundStyle(theme.color("muted"))
        .frame(height: Self.height)
        .background(theme.color("panel"))
        .overlay(alignment: .top) { theme.color("border").frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("status-bar")
    }

    private var commands: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    if model.history.entries.isEmpty { Text("Ready") }
                    ForEach(model.history.entries) { entry in
                        let isLast = entry.id == model.history.entries.last?.id
                        Text(entry.text).foregroundStyle(theme.color(isLast ? "fg" : "muted")).id(entry.id)
                            .accessibilityIdentifier(isLast ? "last-command" : "earlier-command")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
            }
            .defaultScrollAnchor(.bottom)
            .onChange(of: model.history.entries.last?.id) { _, last in
                // The new line has no place yet, so scrolling at once could stop short of it.
                if let last { Task { reader.scrollTo(last, anchor: .bottom) } }
            }
        }
        .help("The commands so far. Scroll to see earlier ones.")
        .accessibilityIdentifier("command-history")
    }

    private var details: some View {
        let info = SelectionInfo(model)
        return VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 16) {
                Text(info.title).foregroundStyle(theme.color("fg")).truncationMode(.middle).help("What is selected, and the last thing done to it")
                    .accessibilityIdentifier("object-type")
                Spacer(minLength: 0)
                Text(Self.version).monospacedDigit().help("Version").accessibilityIdentifier("version")
            }
            HStack(spacing: 16) {
                Text(info.layer).help(model.selection.isEmpty ? "New objects go to this layer" : "Where the selection is")
                    .accessibilityIdentifier("object-layer")
                if let id = info.id {
                    Text("ID: \(id)").textSelection(.enabled).truncationMode(.middle).help("The object's ID in the file")
                        .accessibilityIdentifier("object-id")
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 16) {
                ForEach(info.measures, id: \.name) { row in
                    Text("\(row.name): \(row.value)").monospacedDigit().textSelection(.enabled).help("\(row.name), without the width of the line")
                        .accessibilityIdentifier("object-\(row.name.lowercased())")
                }
                Spacer(minLength: 0)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

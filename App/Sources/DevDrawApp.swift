import DevStyleKit
import SwiftUI

/// DevStyle (https://github.com/jsglazer/devstyle) styles the app's interface. It never changes the colours inside a drawing.
@MainActor
enum AppStyle {
    static let store = DevStyleStore()
}

enum ZoomRange {
    static let minimum: CGFloat = 0.25
    static let maximum: CGFloat = 8

    static func step(_ zoom: CGFloat, by factor: CGFloat) -> CGFloat { min(maximum, max(minimum, zoom * factor)) }
}

@main
struct DevDrawApp: App {
    var body: some Scene {
        WindowGroup {
            ProofScreen().devStyle(AppStyle.store, requested: nil)
        }
        #if os(macOS)
        .defaultSize(width: 1220, height: 900)
        .commands {
            CommandGroup(after: .toolbar) {
                Divider()
                DSStyleProfileMenu(store: AppStyle.store)
            }
        }
        #endif

        #if os(macOS)
            Settings {
                Form { DSStyleSettingsSection(store: AppStyle.store, appName: "DevDraw") }
                    .formStyle(.grouped)
                    .frame(width: 460)
                    .devStyle(AppStyle.store, requested: nil)
            }
        #endif
    }
}

/// Milestone 1: a page of labels for trying out text and math editing. Changes last until the app quits.
struct ProofScreen: View {
    @Environment(\.dsTheme) private var theme
    @State private var scene = ProofScene()
    @State private var zoom: CGFloat = 1
    #if os(iOS)
        @State private var showsSettings = false
    #endif

    var body: some View {
        NavigationStack {
            Canvas(scene: scene, zoom: $zoom, background: theme.platformColor("bg"))
                .ignoresSafeArea(.keyboard)
                .navigationTitle("DevDraw")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                .sheet(isPresented: $showsSettings) { settings }
            #endif
                .toolbar { toolbar }
        }
        .tint(theme.color("accent"))
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button("Zoom Out", systemImage: "minus.magnifyingglass") { zoom = ZoomRange.step(zoom, by: 0.8) }
                .keyboardShortcut("-")
            Button { zoom = 1 } label: { Text(zoom, format: .percent.precision(.fractionLength(0))).monospacedDigit() }
                .keyboardShortcut("0")
                .help("Zoom to 100%")
            Button("Zoom In", systemImage: "plus.magnifyingglass") { zoom = ZoomRange.step(zoom, by: 1.25) }
                .keyboardShortcut("=")
            Button("Reset Labels", systemImage: "arrow.counterclockwise") { scene.reset() }
                .help("Put every label back to its original text")
            #if os(iOS)
                Button("Style", systemImage: "paintpalette") { showsSettings = true }
            #endif
        }
    }

    #if os(iOS)
        private var settings: some View {
            NavigationStack {
                Form { DSStyleSettingsSection(store: AppStyle.store, appName: "DevDraw") }
                    .navigationTitle("Style")
                    .toolbar { Button("Done") { showsSettings = false } }
            }
        }
    #endif
}

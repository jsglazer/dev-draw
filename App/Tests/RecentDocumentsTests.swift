#if os(macOS)
    import AppKit
    import Testing

    @testable import DevDraw

    @MainActor
    struct RecentDocumentsTests {
        @Test func theFolderTellsFilesWithOneNameApart() {
            let urls = ["/a/plan.devdraw", "/b/plan.devdraw", "/b/map.devdraw"].map { URL(filePath: $0) }
            #expect(RecentMenu.titles(for: urls) == ["plan.devdraw — a", "plan.devdraw — b", "map.devdraw"])
        }

        @Test func theAppRemembersFifteenFiles() {
            #expect(NSDocumentController.shared is DocumentController)
            #expect(NSDocumentController.shared.maximumRecentDocumentCount == 15)
        }

        /// A second Open Recent, from AppKit, would stay empty.
        @Test func theFileMenuHasOneOpenRecent() {
            let file = NSApp.mainMenu?.items.compactMap(\.submenu).first { $0.title == "File" }
            #expect(file?.items.filter { $0.title == "Open Recent" }.count == 1)
        }
    }
#endif

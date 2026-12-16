import CoreText
import DevDrawCore
import DevDrawRender
import Foundation
import Observation

/// The fonts that this device has beyond those in the app.
///
/// The Mac uses what is installed there. iPadOS has no place where a person can install a font file, so the app keeps a folder of its own.
@MainActor
@Observable
final class FontLibrary {
    static let shared = FontLibrary()

    /// Families that someone has added to this device.
    private(set) var added: [LabelFont] = []
    /// Goes up whenever labels may look different.
    private(set) var version = 0

    private init() { load() }

    /// Looks for fonts that came or went.
    func load() {
        #if os(iOS)
            registerFiles()
        #endif
        let found = LabelFonts.added()
        guard found != added else { return }
        added = found
        LabelFonts.reload()
        version += 1
    }

    func isAvailable(_ font: LabelFont) -> Bool {
        _ = version
        return LabelFonts.isAvailable(font)
    }

    #if os(iOS)
        /// Files shows this folder under On My iPad.
        static let folder = URL.documentsDirectory.appending(path: "Fonts")
        private var registered: Set<URL> = []

        private var files: [URL] {
            let files = (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? []
            return files.filter { ["ttf", "otf", "ttc"].contains($0.pathExtension.lowercased()) }
        }

        private func registerFiles() {
            let files = Set(files)
            for url in registered.subtracting(files) { CTFontManagerUnregisterFontsForURL(url as CFURL, .process, nil) }
            for url in files.subtracting(registered) { CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) }
            registered = files
        }

        /// Copies font files into the app's folder.
        /// - Returns: the names of files that are not fonts.
        func add(_ urls: [URL]) throws -> [String] {
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            var refused: [String] = []
            for url in urls {
                let isOpen = url.startAccessingSecurityScopedResource()
                defer { if isOpen { url.stopAccessingSecurityScopedResource() } }
                let data = try Data(contentsOf: url)
                guard CTFontManagerCreateFontDescriptorFromData(data as CFData) != nil else {
                    refused.append(url.lastPathComponent)
                    continue
                }
                try data.write(to: Self.folder.appending(path: url.lastPathComponent), options: .atomic)
            }
            load()
            return refused
        }

        /// Deletes the files of a family from the app's folder.
        func remove(_ font: LabelFont) throws {
            for url in files {
                let fonts = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor] ?? []
                let names = fonts.compactMap { CTFontDescriptorCopyAttribute($0, kCTFontFamilyNameAttribute) as? String }
                if names.contains(font.rawValue) { try FileManager.default.removeItem(at: url) }
            }
            load()
        }
    #endif
}

extension DocumentModel {
    /// Fonts of the drawing that this device does not have.
    var missingFonts: [String] { session.drawing.fonts.filter { !FontLibrary.shared.isAvailable($0) }.map(\.rawValue).sorted() }
}

import CoreText
import DevDrawCore
import Foundation

/// Which fonts a label can have on this device.
public enum LabelFonts {
    /// Families that come with both macOS and iPadOS. They can differ a little between versions of the system.
    private static let shared = [
        "Arial", "Avenir Next", "Baskerville", "Courier New", "Didot", "Futura", "Georgia", "Gill Sans", "Helvetica Neue", "Menlo", "Optima", "Palatino",
        "Times New Roman", "Trebuchet MS", "Verdana",
    ]

    /// Those that this device has.
    public static let system: [LabelFont] = shared.compactMap(LabelFont.init).filter(isAvailable)

    /// Whether labels are shown in the font itself, and not in the one that stands in for it.
    public static func isAvailable(_ font: LabelFont) -> Bool { DrawingFonts.isAvailable(font) }

    /// Families that did not come with the system: installed on the Mac, or registered by the app.
    public static func added() -> [LabelFont] {
        let all = CTFontCollectionCreateMatchingFontDescriptors(CTFontCollectionCreateFromAvailableFonts(nil)) as? [CTFontDescriptor] ?? []
        let names = all.compactMap { descriptor -> String? in
            guard let url = CTFontDescriptorCopyAttribute(descriptor, kCTFontURLAttribute) as? URL else { return nil }
            // Fonts inside an app belong to the app, such as those of the equations.
            guard !url.path.contains("/System/Library/"), !url.path.contains(".bundle/"), !url.path.contains(".app/") else { return nil }
            return CTFontDescriptorCopyAttribute(descriptor, kCTFontFamilyNameAttribute) as? String
        }
        let known = Set(LabelFont.bundled + system)
        return Set(names.compactMap(LabelFont.init)).subtracting(known).sorted { $0.rawValue.localizedStandardCompare($1.rawValue) == .orderedAscending }
    }

    /// Looks for fonts again. Call this after some were added or removed.
    public static func reload() { DrawingFonts.reload() }
}

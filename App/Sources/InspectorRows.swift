import DevDrawCore
import DevDrawRender
import SwiftUI

/// A number that can be typed or stepped.
struct NumberRow: View {
    let name: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step = 1.0

    var body: some View {
        LabeledContent(name) {
            HStack(spacing: 6) {
                TextField(name, value: limited, format: .number.precision(.fractionLength(0 ... 2)).grouping(.never))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .frame(minWidth: 50, maxWidth: 80)
                #if os(iOS)
                    .keyboardType(.numbersAndPunctuation)
                #endif
                Stepper(name, value: limited, in: range, step: step).labelsHidden()
            }
        }
    }

    private var limited: Binding<Double> { Binding { value } set: { value = min(range.upperBound, max(range.lowerBound, $0)) } }
}

/// A length on the page, shown in the unit that the user has chosen.
struct LengthRow: View {
    let name: String
    /// In points.
    @Binding var value: Double
    let range: ClosedRange<Double>
    let unit: MeasureUnit

    var body: some View {
        NumberRow(
            name: "\(name) (\(unit.symbol))", value: Binding { value / unit.points } set: { value = $0 * unit.points },
            range: range.lowerBound / unit.points ... range.upperBound / unit.points, step: step,
        )
    }

    private var step: Double {
        switch unit {
        case .pixels, .millimeters: 1
        case .inches: 0.25
        case .centimeters: 0.1
        }
    }
}

/// Chooses between an infinite canvas and a page of some size.
struct PaperRows: View {
    @Binding var paper: Paper?
    let unit: MeasureUnit
    /// Keeps the fields open while a custom size happens to be that of a standard one.
    @State private var isCustom = false

    private enum Choice: Hashable {
        case infinite, custom
        case format(Paper.Format)
    }

    private var choice: Choice {
        guard let paper else { return .infinite }
        guard !isCustom, let format = paper.format else { return .custom }
        return .format(format)
    }

    var body: some View {
        Picker("Page", selection: Binding { choice } set: { choose($0) }) {
            Text("Infinite Canvas").tag(Choice.infinite)
            Divider()
            ForEach(Paper.Format.allCases, id: \.self) { Text($0.rawValue.capitalized).tag(Choice.format($0)) }
            Text("Custom").tag(Choice.custom)
        }
        if let paper {
            Picker("Direction", selection: Binding { paper.isLandscape } set: { if $0 != paper.isLandscape { self.paper = paper.turned } }) {
                Text("Portrait").tag(false)
                Text("Landscape").tag(true)
            }
            .pickerStyle(.segmented)
            if choice == .custom {
                LengthRow(name: "Page width", value: Binding { paper.width } set: { self.paper?.width = $0 }, range: Paper.sizes, unit: unit)
                LengthRow(name: "Page height", value: Binding { paper.height } set: { self.paper?.height = $0 }, range: Paper.sizes, unit: unit)
            } else {
                LabeledContent("Size", value: "\(text(paper.width)) × \(text(paper.height)) \(unit.symbol)")
            }
        }
    }

    private func text(_ length: Double) -> String { (length / unit.points).formatted(.number.precision(.fractionLength(0 ... 2)).grouping(.never)) }

    private func choose(_ choice: Choice) {
        isCustom = choice == .custom
        switch choice {
        case .infinite: paper = nil
        case .custom: if paper == nil { paper = Paper.Format.letter.paper }
        case let .format(format): paper = paper?.isLandscape == true ? format.paper.turned : format.paper
        }
    }
}

/// Chooses the font of labels, from those in the app and those on the device.
struct FontPicker: View {
    @Binding var font: LabelFont
    private let library = FontLibrary.shared

    var body: some View {
        Picker("Font", selection: $font) {
            if !library.isAvailable(font) { Text("\(font.rawValue) (missing)").tag(font) }
            Section("Same on every device") {
                ForEach(LabelFont.bundled, id: \.self) { Text($0 == .latinModernRoman ? "Latin Modern Roman (LaTeX)" : $0.rawValue).tag($0) }
            }
            if !library.added.isEmpty { Section("Added to this device") { rows(library.added) } }
            Section("Mac and iPad") { rows(LabelFonts.system) }
            // A name from a file, such as a font of the system that is not in the list.
            if library.isAvailable(font), !(LabelFont.bundled + library.added + LabelFonts.system).contains(font) { Text(font.rawValue).tag(font) }
        }
    }

    private func rows(_ fonts: [LabelFont]) -> some View { ForEach(fonts, id: \.self) { Text($0.rawValue).tag($0) } }
}

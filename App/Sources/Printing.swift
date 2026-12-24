import DevDrawCore
import DevDrawRender
import DevStyleKit
import SwiftUI

/// How a print fills the paper.
enum PrintScale: String, CaseIterable {
    case shrink, fit, actual

    var title: String {
        switch self {
        case .shrink: "Shrink if Needed"
        case .fit: "Fit to Paper"
        case .actual: "Actual Size"
        }
    }
}

/// Asks what to print, and then opens the print dialog of the system.
struct PrintSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dsTheme) private var theme
    let model: DocumentModel
    @AppStorage("printArea") private var area = AreaChoice.extents
    @AppStorage("printScale") private var scale = PrintScale.shrink
    @State private var problem: String?

    var body: some View {
        #if os(macOS)
            VStack(spacing: 0) {
                form
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Print…", action: printDrawing).keyboardShortcut(.defaultAction)
                }
                .padding([.horizontal, .bottom], 20)
                .pushButtons()
            }
            .frame(width: 440)
        #else
            NavigationStack {
                form
                    .navigationTitle("Print")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                        ToolbarItem(placement: .confirmationAction) { Button("Print…", action: printDrawing) }
                    }
            }
            .presentationDetents([.medium, .large])
        #endif
    }

    private var form: some View {
        Form {
            AreaRows(model: model, choice: $area)
            #if os(macOS)
                Picker("Size", selection: $scale) { ForEach(PrintScale.allCases, id: \.self) { Text($0.title).tag($0) } }
            #endif
            if let problem { Text(problem).foregroundStyle(theme.color("error")) }
        }
        .formStyle(.grouped).pushButtons()
    }

    private func printDrawing() {
        do {
            model.printJob = try (model.printout(area), scale)
            dismiss()
        } catch { problem = error.localizedDescription }
    }
}

extension DocumentModel {
    /// What is sent to the printer. Text and lines stay sharp at any size.
    func printout(_ choice: AreaChoice) throws -> Data {
        var options = ExportOptions(isTransparent: true)
        options.area = choice.area(in: self)
        return try DrawingExporter.data(for: page, variables, as: .pdf, options)
    }

    func sendPrintJob() {
        guard let job = printJob else { return }
        printJob = nil
        host?.printPDF(job.pdf, job.scale)
    }
}

#if os(macOS)
    import PDFKit

    extension DrawingDocument {
        func printPDF(_ data: Data, _ scale: PrintScale) {
            guard let operation = printOperation(for: data, scale) else { return }
            Task {
                // The sheet that asked for this has to be gone before the next one comes.
                for _ in 0 ..< 40 where windowForSheet?.attachedSheet != nil { try? await Task.sleep(for: .milliseconds(50)) }
                guard let window = windowForSheet else { return }
                operation.runModal(for: window, delegate: self, didRun: #selector(didPrint), contextInfo: nil)
            }
        }

        @objc private func didPrint(_: NSPrintOperation, success: Bool, contextInfo _: UnsafeMutableRawPointer?) {
            if success { model?.note("Print “\(drawingName)”") }
        }

        func printOperation(for data: Data, _ scale: PrintScale) -> NSPrintOperation? {
            let mode: PDFPrintScalingMode = switch scale {
            case .shrink: .pageScaleDownToFit
            case .fit: .pageScaleToFit
            case .actual: .pageScaleNone
            }
            let info = printInfo.copy() as? NSPrintInfo ?? printInfo
            let operation = PDFDocument(data: data)?.printOperation(for: info, scalingMode: mode, autoRotate: true)
            operation?.jobTitle = drawingName
            return operation
        }
    }
#else
    extension DrawingDocument {
        func printPDF(_ data: Data, _: PrintScale) {
            let info = UIPrintInfo(dictionary: nil)
            info.jobName = drawingName
            info.outputType = .general
            let controller = UIPrintInteractionController.shared
            controller.printInfo = info
            controller.printingItem = data
            controller.present(animated: true) { [weak self] _, isDone, _ in
                if isDone, let self { model?.note("Print “\(drawingName)”") }
            }
        }
    }
#endif

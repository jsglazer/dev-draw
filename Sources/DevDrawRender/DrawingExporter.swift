import CoreGraphics
import DevDrawCore
import Foundation

public enum ExportFormat: String, CaseIterable, Sendable, Identifiable {
    case png, pdf, svg
    public var id: Self { self }
}

public struct ExportOptions: Equatable, Sendable {
    /// Leaves out the white background.
    public var isTransparent: Bool
    /// Pixels per point, for PNG.
    public var scale: Double
    /// Space around the drawing, in points.
    public var margin: Double
    /// Shows the page's paper, with everything that is on it, instead of cutting the picture to the drawing.
    public var isWholePage = false

    public static let scales = 0.1 ... 10.0

    public init(isTransparent: Bool = false, scale: Double = 2, margin: Double = 10) {
        self.isTransparent = isTransparent
        self.scale = scale
        self.margin = margin
    }
}

public enum ExportError: LocalizedError, Equatable {
    case emptyPage
    case tooLarge(megapixels: Int)
    case failed
    case noPaper

    public var errorDescription: String? {
        switch self {
        case .emptyPage: "The page is empty, so there is nothing to export."
        case let .tooLarge(megapixels): "The picture would have \(megapixels) million pixels. Choose a smaller scale, or export PDF or SVG."
        case .failed: "The drawing could not be exported."
        case .noPaper: "The page has no size. Choose one in the inspector, or export only the drawing."
        }
    }
}

/// Turns a page into the contents of a PNG, PDF or SVG file, cut to what is on it. It writes no files.
@MainActor
public enum DrawingExporter {
    private static let maxPixels = 100_000_000.0
    private static let paper = RGBA(red: 1, green: 1, blue: 1)

    /// - Parameter variables: the values stored in the page's drawing.
    public static func data(
        for page: Page, _ variables: LabelVariables, as format: ExportFormat, _ options: ExportOptions = ExportOptions(),
    ) throws -> Data {
        let renderer = DrawingRenderer(variables: variables)
        guard let content = renderer.bounds(of: page) else { throw ExportError.emptyPage }
        var area = content.insetBy(dx: -options.margin, dy: -options.margin).integral
        if options.isWholePage {
            guard let sheet = page.sheet else { throw ExportError.noPaper }
            area = sheet
        }
        switch format {
        case .png: return try png(page, area, renderer, options)
        case .pdf: return try pdf(page, area, renderer, options)
        case .svg:
            let surface = SVGSurface()
            renderer.draw(page, on: surface)
            return Data(surface.document(showing: area, background: options.isTransparent ? nil : paper).utf8)
        }
    }

    private static func draw(_ page: Page, _ area: CGRect, _ renderer: DrawingRenderer, _ options: ExportOptions, in context: CGContext) {
        // The page's y axis points down.
        context.translateBy(x: 0, y: area.height)
        context.scaleBy(x: 1, y: -1)
        context.translateBy(x: -area.minX, y: -area.minY)
        let surface = ContextSurface(context: context)
        if !options.isTransparent { surface.fill(CGPath(rect: area, transform: nil), paper) }
        renderer.draw(page, on: surface)
    }

    private static func png(_ page: Page, _ area: CGRect, _ renderer: DrawingRenderer, _ options: ExportOptions) throws -> Data {
        let width = (area.width * options.scale).rounded(.up), height = (area.height * options.scale).rounded(.up)
        guard width * height <= maxPixels else { throw ExportError.tooLarge(megapixels: Int(width * height / 1_000_000)) }
        guard let context = PNGFile.context(width: Int(width), height: Int(height)) else { throw ExportError.failed }
        context.scaleBy(x: width / area.width, y: height / area.height)
        draw(page, area, renderer, options, in: context)
        guard let image = context.makeImage(), let data = PNGFile.data(image, scale: options.scale) else { throw ExportError.failed }
        return data
    }

    private static func pdf(_ page: Page, _ area: CGRect, _ renderer: DrawingRenderer, _ options: ExportOptions) throws -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: area.size)
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { throw ExportError.failed }
        context.beginPDFPage(nil)
        draw(page, area, renderer, options, in: context)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }
}

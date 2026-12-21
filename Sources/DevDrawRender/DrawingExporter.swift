import CoreGraphics
import DevDrawCore
import Foundation

public enum ExportFormat: String, CaseIterable, Sendable, Identifiable {
    case png, jpeg, pdf, svg
    public var id: Self { self }
    /// Made of pixels, so it has a scale.
    public var isPicture: Bool { self == .png || self == .jpeg }
    public var fileExtension: String { self == .jpeg ? "jpg" : rawValue }

    public init?(fileExtension: String) {
        let name = fileExtension.lowercased()
        self.init(rawValue: name == "jpg" ? "jpeg" : name)
    }
}

/// How much of a page an export or print shows.
public enum ExportArea: Equatable, Sendable {
    /// Everything on the layers that are printed, cut to the drawing.
    case extents
    /// Only these objects, cut to them.
    case selection(Set<String>)
    /// What is inside a rectangle of the page, such as the part on screen.
    case rectangle(CGRect)
    /// The page's paper, with everything that is on it.
    case page
}

public struct ExportOptions: Equatable, Sendable {
    /// Leaves out the white background. A JPEG always has one.
    public var isTransparent: Bool
    /// Pixels per point, for PNG and JPEG.
    public var scale: Double
    /// Space around the drawing or selection, in points.
    public var margin: Double
    public var area = ExportArea.extents

    public static let scales = 0.1 ... 10.0

    public init(isTransparent: Bool = false, scale: Double = 2, margin: Double = 10) {
        self.isTransparent = isTransparent
        self.scale = scale
        self.margin = margin
    }
}

public enum ExportError: LocalizedError, Equatable {
    case emptyPage
    case emptySelection
    case tooLarge(megapixels: Int)
    case failed
    case noPaper

    public var errorDescription: String? {
        switch self {
        case .emptyPage: "There is nothing to export. The page is empty, or its layers are not set to print."
        case .emptySelection: "Nothing is selected, so there is nothing to export."
        case let .tooLarge(megapixels): "The picture would have \(megapixels) million pixels. Choose a smaller scale, or export PDF or SVG."
        case .failed: "The drawing could not be exported."
        case .noPaper: "The page has no size. Choose one in the inspector, or export only the drawing."
        }
    }
}

/// Turns a page into the contents of a PNG, JPEG, PDF or SVG file, cut to what is on it. It writes no files.
@MainActor
public enum DrawingExporter {
    private static let maxPixels = 100_000_000.0
    private static let paper = RGBA(red: 1, green: 1, blue: 1)

    /// - Parameter variables: the values stored in the page's drawing.
    public static func data(
        for page: Page, _ variables: LabelVariables, as format: ExportFormat, _ options: ExportOptions = ExportOptions(),
    ) throws -> Data {
        let renderer = DrawingRenderer(variables: variables)
        let content = try content(of: page, renderer, options)
        switch format {
        case .png, .jpeg: return try picture(content, as: format, renderer, options)
        case .pdf: return try pdf(content, renderer, options)
        case .svg:
            let surface = SVGSurface()
            renderer.draw(content.objects, of: page, on: surface)
            return Data(surface.document(showing: content.area, background: options.isTransparent ? nil : paper).utf8)
        }
    }

    /// What an export shows: some objects of a page, and a part of it.
    private struct Content {
        let page: Page
        let objects: [DrawingObject]
        let area: CGRect
    }

    private static func content(of page: Page, _ renderer: DrawingRenderer, _ options: ExportOptions) throws -> Content {
        var objects = page.printed
        // What the user has picked by hand is wanted, whatever its layer says.
        if case let .selection(ids) = options.area { objects = page.stacked.filter { ids.contains($0.id) } }
        let bounds = renderer.bounds(of: objects, on: page)?.insetBy(dx: -options.margin, dy: -options.margin).integral
        switch options.area {
        case .extents:
            guard let bounds else { throw ExportError.emptyPage }
            return Content(page: page, objects: objects, area: bounds)
        case .selection:
            guard let bounds else { throw ExportError.emptySelection }
            return Content(page: page, objects: objects, area: bounds)
        case let .rectangle(area):
            guard bounds != nil, area.width >= 1, area.height >= 1 else { throw ExportError.emptyPage }
            return Content(page: page, objects: objects, area: area.integral)
        case .page:
            guard bounds != nil else { throw ExportError.emptyPage }
            guard let sheet = page.sheet else { throw ExportError.noPaper }
            return Content(page: page, objects: objects, area: sheet)
        }
    }

    private static func draw(_ content: Content, _ renderer: DrawingRenderer, _ options: ExportOptions, in context: CGContext) {
        let area = content.area
        // The page's y axis points down.
        context.translateBy(x: 0, y: area.height)
        context.scaleBy(x: 1, y: -1)
        context.translateBy(x: -area.minX, y: -area.minY)
        let surface = ContextSurface(context: context)
        if !options.isTransparent { surface.fill(CGPath(rect: area, transform: nil), paper) }
        renderer.draw(content.objects, of: content.page, on: surface)
    }

    private static func picture(_ content: Content, as format: ExportFormat, _ renderer: DrawingRenderer, _ options: ExportOptions) throws -> Data {
        var options = options
        if format == .jpeg { options.isTransparent = false }
        let area = content.area
        let width = (area.width * options.scale).rounded(.up), height = (area.height * options.scale).rounded(.up)
        guard width * height <= maxPixels else { throw ExportError.tooLarge(megapixels: Int(width * height / 1_000_000)) }
        guard let context = PNGFile.context(width: Int(width), height: Int(height)) else { throw ExportError.failed }
        context.scaleBy(x: width / area.width, y: height / area.height)
        draw(content, renderer, options, in: context)
        guard let image = context.makeImage(), let data = PNGFile.data(image, scale: options.scale, isJPEG: format == .jpeg) else { throw ExportError.failed }
        return data
    }

    private static func pdf(_ content: Content, _ renderer: DrawingRenderer, _ options: ExportOptions) throws -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: content.area.size)
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { throw ExportError.failed }
        context.beginPDFPage(nil)
        draw(content, renderer, options, in: context)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }
}

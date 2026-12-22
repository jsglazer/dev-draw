import DevDrawCore
import DevDrawRender
import Foundation

/// Bringing in picture files: from the import dialog, by drag and drop, or by pasting.
///
/// An SVG becomes shapes that can be edited. Any other picture is placed as it is, to be drawn on.
extension DocumentModel {
    /// The middle of what is on screen.
    var screenCenter: CGPoint { visibleRect().flatMap { $0.isEmpty ? nil : CGPoint(x: $0.midX, y: $0.midY) } ?? visibleCenter }

    /// - Parameter point: where the middle of the first one goes. The middle of the screen without one.
    func importPictures(_ urls: [URL], at point: CGPoint? = nil) async {
        var files: [(name: String, data: Data?)] = []
        for url in urls {
            // Away from the main thread, because a file in the cloud may first have to be downloaded.
            let data = await Task.detached {
                let isOpen = url.startAccessingSecurityScopedResource()
                defer { if isOpen { url.stopAccessingSecurityScopedResource() } }
                return ImageLibrary.contents(of: url)
            }.value
            files.append((url.lastPathComponent, data))
        }
        await importPictures(files, at: point)
    }

    func importPictures(_ files: [(name: String, data: Data?)], at point: CGPoint? = nil) async {
        guard !files.isEmpty else { return }
        endEditing()
        finishPolygon()
        if explainBlockedLayer() { return beep() }
        let start = point ?? screenCenter
        var added: Set<DrawingObject.ID> = [], problems: [String] = []
        for (index, file) in files.enumerated() {
            do {
                guard let data = file.data else { throw ImageLibrary.Problem.unreadable(file.name) }
                let (objects, notes) = try await Self.objects(from: data, name: file.name, renderer)
                // Several files do not cover each other completely.
                let middle = CGPoint(x: start.x + 20 * Double(index), y: start.y + 20 * Double(index))
                let count = page.objects.count
                addCentered(objects, at: middle)
                guard page.objects.count > count else { throw ImageLibrary.Problem.notAPicture(file.name) }
                note((["Import “\(file.name)”"] + (notes.isEmpty ? [] : [notes.joined(separator: ", ")])).joined(separator: ": "))
                remember("Import", on: selection)
                added.formUnion(selection)
            } catch { problems.append(error.localizedDescription) }
        }
        select(added.intersection(page.editable.map(\.id)))
        problems.forEach(note)
        if !problems.isEmpty { beep() }
    }

    /// The objects that a file becomes, and what is different about them.
    private static func objects(from data: Data, name: String, _ renderer: DrawingRenderer) async throws -> ([DrawingObject], notes: [String]) {
        guard data.count <= ImageLibrary.maxSize else { throw ImageLibrary.Problem.notAPicture(name) }
        if PictureImport.picture(from: data) == nil, let drawing = SVGDrawing(data, measure: renderer.lineSize) { return (drawing.objects, drawing.notes) }
        let picture = try await ImageLibrary.picture(from: data, name: name)
        var shape = DrawingShape(id: "image", kind: .image, x: 0, y: 0, width: picture.width, height: picture.height)
        (shape.image, shape.fields) = (picture.image, picture.fields)
        let title = (name as NSString).deletingPathExtension
        shape.name = title.isEmpty || title.utf16.count > 200 ? nil : title
        let isSVG = PictureImport.picture(from: data) == nil
        return ([.shape(shape)], isSVG ? ["placed as a picture, because it cannot be taken apart into shapes"] : [])
    }
}

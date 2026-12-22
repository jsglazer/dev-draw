#if os(macOS)
    import AppKit
    @testable import DevDrawCore
    @testable import DevDrawRender
    import Testing

    /// An SVG file that became shapes has to look like the file.
    @MainActor
    struct SVGShapesTests {
        private static let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" width="240" height="160" viewBox="0 0 240 160">
          <style>.leaf { fill: #2e8b57; stroke: #123; stroke-width: 2 }</style>
          <rect x="4" y="4" width="70" height="40" rx="8" fill="#ffd700" stroke="#c00" stroke-width="3"/>
          <g transform="translate(120 30) rotate(25)"><rect x="-25" y="-12" width="50" height="24" fill="#4682b4"/><circle r="6" fill="white"/></g>
          <path class="leaf" d="M170 60C170 20 230 20 230 60S170 100 170 60z"/>
          <path fill="#803" fill-rule="evenodd" d="M10 100a30 30 0 1060 0 30 30 0 10-60 0zM25 100a15 15 0 1030 0 15 15 0 10-30 0z"/>
          <path fill="#036" transform="skewX(-10)" d="M120 80h40v60h-40zm10 10v40h20v-40z"/>
          <ellipse cx="200" cy="130" rx="30" ry="15" fill="none" stroke="#639" stroke-width="4"/>
          <polyline points="80,60 95,75 80,90" fill="none" stroke="black" stroke-width="2"/>
        </svg>
        """

        private func pixels(_ draw: (CGContext) -> Void) throws -> [UInt8] {
            var bytes = [UInt8](repeating: 255, count: 240 * 160 * 4)
            let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            let context = try #require(CGContext(
                data: &bytes, width: 240, height: 160, bitsPerComponent: 8, bytesPerRow: 960, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue,
            ))
            draw(context)
            context.flush()
            let data = try #require(context.data)
            return Array(UnsafeRawBufferPointer(start: data, count: bytes.count))
        }

        @Test func shapesLookLikeTheFile() throws {
            let data = Data(Self.svg.utf8), image = try #require(NSImage(data: data)), drawing = try #require(SVGDrawing(data))
            #expect(drawing.notes.isEmpty)
            let blank = Drawing.blank, page = blank.pages[0]
            let shown = blank.applying(drawing.objects.map { .insert($0, page: page.id, index: .max) }).pages[0]
            #expect(shown.objects.count == drawing.objects.count)
            let expected = try pixels { context in
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
                image.draw(in: NSRect(x: 0, y: 0, width: 240, height: 160))
                NSGraphicsContext.restoreGraphicsState()
            }
            let found = try pixels { context in
                context.translateBy(x: 0, y: 160)
                context.scaleBy(x: 1, y: -1)
                DrawingRenderer().draw(shown.objects, of: shown, on: ContextSurface(context: context))
            }
            // Edges are smoothed a little differently, so only clear differences count.
            let wrong = stride(from: 0, to: expected.count, by: 4)
                .filter { place in (0 ..< 3).contains { abs(Int(expected[place + $0]) - Int(found[place + $0])) > 100 } }
            #expect(wrong.count < 60, "\(wrong.count) pixels, first at \(wrong.prefix(5).map { ($0 / 4 % 240, $0 / 960) })")
        }

        @Test func aTextFitsOnItsLine() throws {
            let renderer = DrawingRenderer()
            let data = Data("<svg width=\"300\" height=\"40\"><text x=\"10\" y=\"30\" font-size=\"20\">A rather long text that must not wrap</text></svg>".utf8)
            let drawing = try #require(SVGDrawing(data, measure: renderer.lineSize))
            guard case let .shape(shape)? = drawing.objects.first else { Issue.record("no text"); return }
            let one = try #require(renderer.lineSize(of: shape.label))
            #expect(shape.width > 300 && shape.width < 400 && renderer.textHeight(of: shape) == one.height)
            #expect(abs(shape.y + one.baseline - 30) < 0.01)
        }
    }
#endif

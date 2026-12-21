import Foundation

#if os(macOS)
    import AppKit
#else
    import UIKit
    import WebKit
#endif

/// Turns an SVG file into a PNG, because a drawing holds PNG, JPEG and GIF pictures.
@MainActor
enum SVGRaster {
    /// Enough pixels to stay sharp when the picture is made larger, up to a limit.
    private static func scale(_ width: Double, _ height: Double) -> Double { max(1, min(4096 / max(width, height), max(4, 512 / max(width, height)))) }

    #if os(macOS)
        static func png(of svg: Data, width: Double, height: Double) async -> Data? {
            let scale = scale(width, height), size = NSSize(width: (width * scale).rounded(), height: (height * scale).rounded())
            guard let image = NSImage(data: svg), image.isValid, let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0,
            )?.retagging(with: .sRGB) else { return nil }
            // With its size in points, the file also says how large the picture is meant to be.
            bitmap.size = NSSize(width: width, height: height)
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            NSGraphicsContext.current?.imageInterpolation = .high
            image.draw(in: NSRect(origin: .zero, size: bitmap.size))
            return bitmap.representation(using: .png, properties: [:])
        }
    #else
        /// iOS has no other way to draw an SVG file. As the source of an `img`, it can neither run scripts nor load anything.
        static func png(of svg: Data, width: Double, height: Double) async -> Data? {
            let configuration = WKWebViewConfiguration()
            configuration.defaultWebpagePreferences.allowsContentJavaScript = false
            configuration.websiteDataStore = .nonPersistent()
            let view = WKWebView(frame: CGRect(x: 0, y: 0, width: width, height: height), configuration: configuration)
            (view.isOpaque, view.backgroundColor, view.scrollView.backgroundColor) = (false, .clear, .clear)
            view.scrollView.contentInsetAdjustmentBehavior = .never
            let loader = PageLoader()
            view.navigationDelegate = loader
            let page = """
            <!DOCTYPE html><meta name="viewport" content="width=\(width), initial-scale=1">\
            <style>*{margin:0;padding:0;background:transparent}img{display:block;width:\(width)px;height:\(height)px}</style>\
            <img src="data:image/svg+xml;base64,\(svg.base64EncodedString())">
            """
            guard await loader.load(page, in: view) else { return nil }
            let snapshot = WKSnapshotConfiguration()
            snapshot.rect = CGRect(x: 0, y: 0, width: width, height: height)
            snapshot.snapshotWidth = NSNumber(value: width * scale(width, height) / UITraitCollection.current.displayScale)
            return try? await view.takeSnapshot(configuration: snapshot).pngData()
        }

        /// Waits until a page is there.
        private final class PageLoader: NSObject, WKNavigationDelegate {
            private var waiting: CheckedContinuation<Bool, Never>?

            func load(_ page: String, in view: WKWebView) async -> Bool {
                await withCheckedContinuation { waiting in
                    self.waiting = waiting
                    view.loadHTMLString(page, baseURL: nil)
                }
            }

            private func finish(_ isLoaded: Bool) {
                waiting?.resume(returning: isLoaded)
                waiting = nil
            }

            func webView(_: WKWebView, didFinish _: WKNavigation?) { finish(true) }
            func webView(_: WKWebView, didFail _: WKNavigation?, withError _: any Error) { finish(false) }
            func webView(_: WKWebView, didFailProvisionalNavigation _: WKNavigation?, withError _: any Error) { finish(false) }
            func webViewWebContentProcessDidTerminate(_: WKWebView) { finish(false) }
        }
    #endif
}

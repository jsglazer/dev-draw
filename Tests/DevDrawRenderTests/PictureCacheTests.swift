import CoreGraphics
@testable import DevDrawCore
@testable import DevDrawRender
import Foundation
import Testing

@MainActor
struct PictureCacheTests {
    private func picture(_ side: Int, _ shade: CGFloat) throws -> ShapeImage {
        let context = try #require(CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue,
        ))
        context.setFillColor(CGColor(gray: shade, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        let data = try #require(context.makeImage().flatMap { PNGFile.data($0, scale: 1) })
        return try #require(ShapeImage(format: .png, bytes: [UInt8](data)))
    }

    /// Each picture takes about 40 KB once decoded, however small its file is.
    @Test func theDecodedPicturesStayWithinTheLimit() throws {
        let cache = PictureCache(limit: 100_000)
        for step in 0 ..< 8 {
            #expect(try cache.picture(of: picture(100, CGFloat(step) / 8)) != nil)
            #expect(cache.size > 0 && cache.size <= 100_000)
        }
        // One that is larger than the limit is still shown.
        #expect(try cache.picture(of: picture(300, 0.5)) != nil)
    }
}

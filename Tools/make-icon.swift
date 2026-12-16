// Draws the app icon and writes App/Resources/Assets.xcassets. Run from the repository root: swift Tools/make-icon.swift
import AppKit

let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

func color(_ hex: Int, _ alpha: Double = 1) -> CGColor {
    let parts = [16, 8, 0].map { CGFloat(hex >> $0 & 0xFF) / 255 }
    return CGColor(colorSpace: space, components: parts + [alpha]) ?? .black
}

let line = color(0xFF7AC6), bright = color(0xFFE3F3), deep = color(0x3A0A2A), glow = color(0xFF3DA8, 0.9)

func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath { CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil) }

func polyline(_ points: [(Double, Double)], closed: Bool = false) -> CGPath {
    let path = CGMutablePath()
    path.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
    if closed { path.closeSubpath() }
    return path
}

/// Everything is drawn on a 1024-point square with y pointing down. The design fills the square; the Mac icon gets its shape from a clip.
func drawIcon(in context: CGContext) {
    func gradient(_ colors: [CGColor], from: CGPoint, to: CGPoint) {
        guard let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil) else { return }
        context.drawLinearGradient(gradient, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    func stroke(_ path: CGPath, _ color: CGColor, _ width: CGFloat, blur: CGFloat = 0) {
        context.saveGState()
        if blur > 0 { context.setShadow(offset: .zero, blur: blur * context.ctm.a, color: glow) }
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setStrokeColor(color)
        context.setLineWidth(width)
        context.addPath(path)
        context.strokePath()
        context.restoreGState()
    }
    func fill(_ path: CGPath, _ color: CGColor, blur: CGFloat = 0) {
        context.saveGState()
        if blur > 0 { context.setShadow(offset: .zero, blur: blur * context.ctm.a, color: glow) }
        context.setFillColor(color)
        context.addPath(path)
        context.fillPath()
        context.restoreGState()
    }

    gradient([color(0xA01F6E), color(0x5C1042), color(0x1C0414)], from: .zero, to: CGPoint(x: 0, y: 1024))
    for step in stride(from: 64.0, to: 1024, by: 64) {
        stroke(polyline([(step, 0), (step, 1024)]), color(0xFFB0DC, 0.07), 2)
        stroke(polyline([(0, step), (1024, step)]), color(0xFFB0DC, 0.07), 2)
    }

    // Circuit traces, each ending in a ring.
    let traces: [[(Double, Double)]] = [
        [(248, 330), (180, 330), (130, 280)], [(248, 520), (112, 520)], [(248, 690), (180, 690), (130, 740)],
        [(760, 700), (840, 700), (890, 750)], [(400, 856), (400, 936)], [(610, 856), (610, 936)],
    ]
    for trace in traces {
        stroke(polyline(trace), color(0xE0559F), 13)
        guard let end = trace.last else { continue }
        let ring = CGPath(ellipseIn: CGRect(x: end.0 - 23, y: end.1 - 23, width: 46, height: 46), transform: nil)
        fill(ring, color(0x1C0414))
        stroke(ring, line, 13, blur: 14)
    }

    // The sheet.
    let sheet = rounded(CGRect(x: 248, y: 168, width: 512, height: 688), 44)
    fill(sheet, deep, blur: 60)
    stroke(sheet, line, 20, blur: 34)

    // A small flowchart: a box, a diamond and a circle, joined by arrows.
    let arrows = [polyline([(390, 372), (390, 446)]), polyline([(360, 420), (390, 450), (420, 420)]),
                  polyline([(390, 630), (390, 690), (520, 690)]), polyline([(494, 660), (524, 690), (494, 720)])]
    arrows.forEach { stroke($0, color(0xFF7AC6), 16, blur: 12) }
    let box = rounded(CGRect(x: 310, y: 244, width: 160, height: 124), 22)
    fill(box, color(0xFF7AC6, 0.28))
    stroke(box, bright, 20, blur: 22)
    let diamond = polyline([(390, 462), (474, 544), (390, 626), (306, 544)], closed: true)
    fill(diamond, color(0xFF7AC6, 0.28))
    stroke(diamond, bright, 20, blur: 22)
    let circle = CGPath(ellipseIn: CGRect(x: 538, y: 622, width: 136, height: 136), transform: nil)
    fill(circle, color(0xFF7AC6, 0.28))
    stroke(circle, bright, 20, blur: 22)

    // The pencil is drawn upright with its tip at the origin, then turned.
    context.saveGState()
    context.translateBy(x: 528, y: 556)
    context.rotate(by: .pi * 0.235)
    let body = polyline([(-52, -110), (52, -110), (52, -440), (-52, -440)], closed: true)
    let outline = CGMutablePath()
    outline.addPath(polyline([(0, 0), (52, -110), (52, -440), (-52, -440), (-52, -110)], closed: true))
    outline.addPath(rounded(CGRect(x: -52, y: -520, width: 104, height: 100), 34))
    fill(outline, line, blur: 46)
    context.saveGState()
    context.addPath(body)
    context.clip()
    gradient([color(0xFFD0EA), color(0xFF8FCF), color(0xF0409F)], from: CGPoint(x: -52, y: 0), to: CGPoint(x: 52, y: 0))
    context.restoreGState()
    fill(polyline([(0, 0), (52, -110), (-52, -110)], closed: true), color(0xFFF2FA))
    fill(polyline([(0, 0), (19, -40), (-19, -40)], closed: true), color(0xF0409F))
    fill(polyline([(-52, -440), (52, -440), (52, -416), (-52, -416)], closed: true), deep)
    fill(polyline([(-52, -400), (52, -400), (52, -384), (-52, -384)], closed: true), deep)
    stroke(polyline([(-52, -110), (52, -110)]), deep, 12)
    context.restoreGState()
}

func png(pixels: Int, isMac: Bool) throws -> Data {
    // iOS refuses icons with transparency.
    let alpha: CGImageAlphaInfo = isMac ? .premultipliedLast : .noneSkipLast
    guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: alpha.rawValue)
    else { throw CocoaError(.fileWriteUnknown) }
    let scale = CGFloat(pixels) / 1024
    context.translateBy(x: 0, y: CGFloat(pixels))
    context.scaleBy(x: scale, y: -scale)
    if isMac {
        // Apple's grid for Mac icons: an 824-point rounded square with a soft shadow.
        let shape = rounded(CGRect(x: 100, y: 100, width: 824, height: 824), 185)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -10 * scale), blur: 24 * scale, color: color(0, 0.35))
        context.setFillColor(deep)
        context.addPath(shape)
        context.fillPath()
        context.restoreGState()
        context.addPath(shape)
        context.clip()
        context.translateBy(x: 100, y: 100)
        context.scaleBy(x: 824.0 / 1024, y: 824.0 / 1024)
    }
    drawIcon(in: context)
    guard let image = context.makeImage(), let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    else { throw CocoaError(.fileWriteUnknown) }
    return data
}

let catalog = URL(filePath: "App/Resources/Assets.xcassets")
let iconSet = catalog.appending(path: "AppIcon.appiconset")
try FileManager.default.createDirectory(at: iconSet, withIntermediateDirectories: true)
let info = #""info": {"author": "xcode", "version": 1}"#
try Data("{\(info)}\n".utf8).write(to: catalog.appending(path: "Contents.json"))
var images = [#"{"filename": "ios-1024.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}"#]
try png(pixels: 1024, isMac: false).write(to: iconSet.appending(path: "ios-1024.png"))
for pixels in [16, 32, 64, 128, 256, 512, 1024] {
    try png(pixels: pixels, isMac: true).write(to: iconSet.appending(path: "mac-\(pixels).png"))
}

for points in [16, 32, 128, 256, 512] {
    for factor in [1, 2] {
        images.append(#"{"filename": "mac-\#(points * factor).png", "idiom": "mac", "scale": "\#(factor)x", "size": "\#(points)x\#(points)"}"#)
    }
}

try Data("{\n  \"images\": [\n    \(images.joined(separator: ",\n    "))\n  ],\n  \(info)\n}\n".utf8).write(to: iconSet.appending(path: "Contents.json"))

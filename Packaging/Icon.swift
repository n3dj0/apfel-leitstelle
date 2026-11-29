import AppKit

// Render the app's waveform mark at each native macOS icon scale.
let destination = URL(fileURLWithPath: CommandLine.arguments[1])
var elements = Data()
let types = [16: ["icp4", "ic11"], 32: ["icp5", "ic12"], 128: ["ic07", "ic13"],
             256: ["ic08", "ic14"], 512: ["ic09", "ic10"]]
func chunk(_ type: String, _ payload: Data) -> Data {
    var length = UInt32(payload.count + 8).bigEndian
    var result = Data(type.utf8)
    withUnsafeBytes(of: &length) { result.append(contentsOf: $0) }
    result.append(payload)
    return result
}
for base in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let side = base * scale
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let graphics = NSGraphicsContext(bitmapImageRep: bitmap) else { fatalError("Cannot create icon bitmap") }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        let context = graphics.cgContext
        context.scaleBy(x: CGFloat(side) / 100, y: CGFloat(side) / 100)
        let rect = CGRect(x: 7, y: 7, width: 86, height: 86)
        let shape = CGPath(roundedRect: rect, cornerWidth: 20, cornerHeight: 20, transform: nil)
        context.addPath(shape)
        context.clip()
        let colors = [CGColor(srgbRed: 0.29, green: 0.51, blue: 0.36, alpha: 1),
                      CGColor(srgbRed: 0.09, green: 0.24, blue: 0.16, alpha: 1)]
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: [0, 1])!
        context.drawLinearGradient(gradient, start: CGPoint(x: 10, y: 92), end: CGPoint(x: 87, y: 9), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.setStrokeColor(CGColor(gray: 1, alpha: 0.1))
        context.setLineWidth(0.55)
        for line in stride(from: 18, through: 82, by: 16) {
            context.move(to: CGPoint(x: line, y: 7)); context.addLine(to: CGPoint(x: line, y: 93))
            context.move(to: CGPoint(x: 7, y: line)); context.addLine(to: CGPoint(x: 93, y: line))
        }
        context.strokePath()
        context.setStrokeColor(CGColor(gray: 1, alpha: 0.98))
        context.setLineWidth(4.5)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.addLines(between: [CGPoint(x: 18, y: 45), CGPoint(x: 33, y: 45), CGPoint(x: 43, y: 67),
                                   CGPoint(x: 53, y: 31), CGPoint(x: 62, y: 54), CGPoint(x: 69, y: 46), CGPoint(x: 82, y: 46)])
        context.strokePath()
        NSGraphicsContext.restoreGraphicsState()
        let png = bitmap.representation(using: .png, properties: [:])!
        elements.append(chunk(types[base]![scale - 1], png))
    }
}
try chunk("icns", elements).write(to: destination)

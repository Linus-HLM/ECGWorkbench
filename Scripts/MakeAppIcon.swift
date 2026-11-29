import AppKit
import ImageIO
import UniformTypeIdentifiers

let output = URL(fileURLWithPath: CommandLine.arguments[1])

func drawIcon(size: Int) throws -> CGImage {
    let pixels = NSSize(width: size, height: size)
    guard let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                                       bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                       colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
          let context = NSGraphicsContext(bitmapImageRep: image) else {
        throw CocoaError(.fileWriteUnknown)
    }

    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = context

    let transform = NSAffineTransform()
    transform.scale(by: pixels.width / 100)
    transform.concat()
    let card = NSBezierPath(roundedRect: NSRect(x: 9, y: 9, width: 82, height: 82),
                            xRadius: 20, yRadius: 20)
    let gradient = NSGradient(starting: NSColor(srgbRed: 0.19, green: 0.23, blue: 0.21, alpha: 1),
                              ending: NSColor(srgbRed: 0.48, green: 0.55, blue: 0.49, alpha: 1))
    gradient?.draw(in: card, angle: 122)
    card.addClip()

    let grid = NSBezierPath()
    for depth in stride(from: 12, through: 92, by: 10) {
        grid.move(to: NSPoint(x: depth, y: 9))
        grid.line(to: NSPoint(x: depth, y: 91))
        grid.move(to: NSPoint(x: 9, y: depth))
        grid.line(to: NSPoint(x: 91, y: depth))
    }
    NSColor.white.withAlphaComponent(0.15).setStroke()
    grid.lineWidth = 0.32
    grid.stroke()

    let trace = NSBezierPath()
    trace.move(to: NSPoint(x: 20, y: 46))
    trace.line(to: NSPoint(x: 29, y: 46))
    trace.curve(to: NSPoint(x: 39, y: 46),
                controlPoint1: NSPoint(x: 32, y: 46), controlPoint2: NSPoint(x: 33, y: 55))
    trace.line(to: NSPoint(x: 44, y: 40))
    trace.line(to: NSPoint(x: 50, y: 71))
    trace.line(to: NSPoint(x: 56, y: 28))
    trace.line(to: NSPoint(x: 63, y: 46))
    trace.curve(to: NSPoint(x: 80, y: 46),
                controlPoint1: NSPoint(x: 70, y: 46), controlPoint2: NSPoint(x: 70, y: 63))
    trace.lineCapStyle = .round
    trace.lineJoinStyle = .round
    trace.lineWidth = 3.6
    NSColor(srgbRed: 0.92, green: 0.94, blue: 0.90, alpha: 1).setStroke()
    trace.stroke()

    guard let graphic = image.cgImage else {
        throw CocoaError(.fileWriteUnknown)
    }
    return graphic
}

let sizes = [16, 32, 64, 128, 256, 512, 1024]
let icon = NSMutableData()
guard let destination = CGImageDestinationCreateWithData(icon, UTType.icns.identifier as CFString,
                                                          sizes.count, nil) else {
    throw CocoaError(.fileWriteUnknown)
}
for size in sizes {
    try CGImageDestinationAddImage(destination, drawIcon(size: size), nil)
}
guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
try (icon as Data).write(to: output, options: .atomic)

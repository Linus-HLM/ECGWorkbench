import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Render the calibrated vector samples without the identifying PDF header.
public enum WaveformImage {
    public static func png(_ tracing: Tracing) -> Data? {
        let rows = tracing.rows
        guard !rows.isEmpty, rows.count <= 12, let longest = rows.map({ $0.end - $0.start }).max(), longest > 0 else { return nil }
        let width = 1440, margin = 42.0
        let pxPerSecond = (Double(width) - 2 * margin) / longest
        let mm = pxPerSecond / tracing.calibration.millimetersPerSecond
        let pxPerMV = mm * tracing.calibration.millimetersPerMillivolt
        let maxima = rows.compactMap { $0.samples.lazy.map(\.millivolts).max() }
        let minima = rows.compactMap { $0.samples.lazy.map(\.millivolts).min() }
        let above = max(80, ceil((maxima.max() ?? 0) * pxPerMV) + 5)
        let below = max(84, ceil(-(minima.min() ?? 0) * pxPerMV) + 5)
        guard (above + below + 33) * Double(rows.count) < 12000 else { return nil }
        let rowHeight = Int(above + below) + 33
        let height = rowHeight * rows.count
        guard let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.setFillColor(gray: 1, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateWithName("Helvetica" as CFString, 13, nil)
        func caption(_ str: String, _ x: Double, _ y: Double) {
            let line = NSAttributedString(string: str, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0.1, alpha: 1)])
            c.textPosition = CGPoint(x: x, y: y)
            CTLineDraw(CTLineCreateWithAttributedString(line), c)
        }
        for (index, row) in rows.enumerated() {
            let bottom = Double(height - (index + 1) * rowHeight) + 9
            let right = margin + (row.end - row.start) * pxPerSecond
            let baseline = bottom + below
            let top = baseline + above
            caption(String(format: "%.1f - %.1f s   |   %.0f mm/s   |   %.0f mm/mV", row.start, row.end,
                           tracing.calibration.millimetersPerSecond, tracing.calibration.millimetersPerMillivolt), margin, top + 5)
            c.saveGState()
            c.clip(to: CGRect(x: margin, y: bottom, width: right - margin, height: top - bottom))
            for i in 0...Int(ceil((right - margin) / mm)) {
                let x = margin + Double(i) * mm
                c.setStrokeColor(gray: i.isMultiple(of: 5) ? 0.78 : 0.91, alpha: 1)
                c.setLineWidth(i.isMultiple(of: 5) ? 0.8 : 0.45)
                c.move(to: CGPoint(x: x, y: bottom)); c.addLine(to: CGPoint(x: x, y: top)); c.strokePath()
            }
            let gridSteps = Int(ceil((top - bottom) / mm))
            for i in -gridSteps...gridSteps {
                let y = baseline + Double(i) * mm
                c.setStrokeColor(gray: i.isMultiple(of: 5) ? 0.78 : 0.91, alpha: 1)
                c.setLineWidth(i.isMultiple(of: 5) ? 0.8 : 0.45)
                c.move(to: CGPoint(x: margin, y: y)); c.addLine(to: CGPoint(x: right, y: y)); c.strokePath()
            }
            c.setStrokeColor(gray: 0.12, alpha: 1); c.setLineWidth(1.4); c.setLineJoin(.round)
            var previous: Double?
            for sample in row.samples {
                let point = CGPoint(x: margin + (sample.time - row.start) * pxPerSecond, y: baseline + sample.millivolts * pxPerMV)
                if let previous, tracing.calibration.adjacentSamples(previous, sample.time) { c.addLine(to: point) }
                else { c.move(to: point) }
                previous = sample.time
            }
            c.strokePath(); c.restoreGState()
        }
        let data = NSMutableData()
        guard let cgImage = c.makeImage(), let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, cgImage, nil)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }
}

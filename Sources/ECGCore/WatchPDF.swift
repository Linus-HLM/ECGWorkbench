import CoreGraphics
import Foundation
import PDFKit

public enum WatchPDF {
    public enum ImportError: LocalizedError {
        case unreadable, calibration, unsupportedTrace

        public var errorDescription: String? {
            switch self {
            case .unreadable: "无法打开这份 PDF。"
            case .calibration: "找不到可核对的走纸速度、增益和采样率，可继续查看原始 PDF。"
            case .unsupportedTrace: "这份 PDF 的矢量波形和时间刻度无法匹配，可继续查看原始 PDF。"
            }
        }
    }

    public static func read(_ data: Data) throws -> Tracing {
        guard let pdf = PDFDocument(data: data), pdf.pageCount == 1,
              let page = pdf.page(at: 0), let pageRef = page.pageRef else {
            throw ImportError.unreadable
        }
        let pageText = page.string ?? ""
        let calibration = try calibration(in: pageText)
        let scanner = PathScanner()
        try scanner.scan(pageRef)
        let pointsPerMillimeter = 72.0 / 25.4
        let pointsPerSecond = calibration.millimetersPerSecond * pointsPerMillimeter
        let pointsPerMillivolt = calibration.millimetersPerMillivolt * pointsPerMillimeter
        let step = pointsPerSecond / calibration.sampleRate

        let candidates = scanner.strips
            .filter { $0.points.count >= Int(calibration.sampleRate * 2) }
            .sorted { $0.bounds.midY > $1.bounds.midY }
        guard !candidates.isEmpty, candidates.count <= 12 else { throw ImportError.unsupportedTrace }

        var rows = [TraceRow]()
        var elapsed = 0.0
        for candidate in candidates {
            let bounds = candidate.bounds
            let nominalDuration = bounds.width / pointsPerSecond
            let duration = nominalDuration.rounded()
            guard (2...20).contains(duration), abs(duration - nominalDuration) < 0.01,
                  let first = candidate.points.first, let last = candidate.points.last,
                  last.x >= bounds.maxX - step * 2, last.x <= bounds.maxX + step,
                  first.x >= bounds.minX - step, first.x < bounds.minX + pointsPerSecond,
                  rows.isEmpty || abs(first.x - bounds.minX) < step * 0.25 else {
                throw ImportError.unsupportedTrace
            }

            let spacings = zip(candidate.points.dropFirst(), candidate.points).map { $0.x - $1.x }
            // The PDF coordinates are rounded. Validate each step before treating a strip as continuous.
            guard spacings.allSatisfy({ abs($0 - step) < max(0.002, step * 0.03) }) else {
                throw ImportError.unsupportedTrace
            }
            // PDF clipping acts at paint time. A continuous polyline can legally leave the
            // strip. Keep its time coordinates and bound amplitudes to the visible range.
            let samples = candidate.points.map { point in
                let y = min(bounds.maxY, max(bounds.minY, point.y))
                return Sample(time: elapsed + (point.x - bounds.minX) / pointsPerSecond,
                              millivolts: (y - bounds.midY) / pointsPerMillivolt,
                              clippedInPDF: abs(y - point.y) > 0.02)
            }
            rows.append(TraceRow(id: rows.count, start: elapsed, end: elapsed + duration,
                                 samples: samples, plotBounds: bounds))
            elapsed += duration
        }
        guard rows.contains(where: { $0.samples.contains { !$0.clippedInPDF } }) else { throw ImportError.unsupportedTrace }
        return Tracing(calibration: calibration, rows: rows, watchReport: WatchReport.read(pageText))
    }

    private static func calibration(in text: String) throws -> Calibration {
        func value(_ suffix: String) -> Double? {
            let pattern = #"([0-9]+(?:[.,][0-9]+)?)\s*"# + suffix
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range(at: 1), in: text) else { return nil }
            return Double(text[range].replacingOccurrences(of: ",", with: "."))
        }

        guard let speed = value(#"mm\s*/\s*s\b"#), (10...100).contains(speed),
              let gain = value(#"mm\s*/\s*mV\b"#), (2...40).contains(gain),
              let rate = value(#"Hz\b"#), (100...2_000).contains(rate) else {
            throw ImportError.calibration
        }
        let lead = text.range(of: #"\bLead\s+I\b|(?:I|Ⅰ)\s*(?:导联|導聯|導程)|(?:导联|導聯|導程)\s*(?:I\b|Ⅰ)"#, options: .regularExpression) != nil
            ? "I 导联式" : "单导联"
        return Calibration(millimetersPerSecond: speed, millimetersPerMillivolt: gain,
                           sampleRate: rate, lead: lead)
    }
}

private final class PathScanner {
    struct Strip {
        let bounds: CGRect
        var points: [CGPoint]
    }

    private struct GraphicsState {
        var transform: CGAffineTransform = .identity
        var clip: CGRect?
    }

    private var graphics = GraphicsState()
    private var stack = [GraphicsState]()
    private var path = [CGPoint]()
    private var rectangle: CGRect?
    private var validPolyline = true
    private(set) var strips = [Strip]()

    private static func context(_ info: UnsafeMutableRawPointer?) -> PathScanner {
        Unmanaged<PathScanner>.fromOpaque(info!).takeUnretainedValue()
    }

    func scan(_ page: CGPDFPage) throws {
        guard let table = CGPDFOperatorTableCreate() else { throw WatchPDF.ImportError.unsupportedTrace }
        defer { CGPDFOperatorTableRelease(table) }
        CGPDFOperatorTableSetCallback(table, "q") { _, ptr in
            let reader = PathScanner.context(ptr)
            reader.stack.append(reader.graphics)
        }
        CGPDFOperatorTableSetCallback(table, "Q") { _, ptr in
            let reader = PathScanner.context(ptr)
            if let previous = reader.stack.popLast() { reader.graphics = previous }
        }
        CGPDFOperatorTableSetCallback(table, "cm") { scanner, ptr in
            guard let values = PathScanner.numbers(6, scanner) else { return }
            let reader = PathScanner.context(ptr)
            let matrix = CGAffineTransform(a: values[0], b: values[1], c: values[2],
                                           d: values[3], tx: values[4], ty: values[5])
            reader.graphics.transform = matrix.concatenating(reader.graphics.transform)
        }
        CGPDFOperatorTableSetCallback(table, "re") { scanner, ptr in
            guard let values = PathScanner.numbers(4, scanner) else { return }
            let reader = PathScanner.context(ptr)
            reader.rectangle = CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
                .applying(reader.graphics.transform).standardized
            reader.validPolyline = false
        }
        CGPDFOperatorTableSetCallback(table, "W") { _, ptr in PathScanner.context(ptr).setClip() }
        CGPDFOperatorTableSetCallback(table, "W*") { _, ptr in PathScanner.context(ptr).setClip() }
        CGPDFOperatorTableSetCallback(table, "m") { scanner, ptr in
            PathScanner.context(ptr).appendPoint(scanner, moving: true)
        }
        CGPDFOperatorTableSetCallback(table, "l") { scanner, ptr in
            PathScanner.context(ptr).appendPoint(scanner, moving: false)
        }
        for operation in ["c", "v", "y", "h"] {
            CGPDFOperatorTableSetCallback(table, operation) { _, ptr in PathScanner.context(ptr).validPolyline = false }
        }
        CGPDFOperatorTableSetCallback(table, "S") { _, ptr in PathScanner.context(ptr).stroke() }
        for operation in ["s", "f", "F", "f*", "B", "B*", "b", "b*", "n"] {
            CGPDFOperatorTableSetCallback(table, operation) { _, ptr in PathScanner.context(ptr).clearPath() }
        }

        let stream = CGPDFContentStreamCreateWithPage(page)
        defer { CGPDFContentStreamRelease(stream) }
        let scanner = CGPDFScannerCreate(stream, table, Unmanaged.passUnretained(self).toOpaque())
        defer { CGPDFScannerRelease(scanner) }
        guard CGPDFScannerScan(scanner) else { throw WatchPDF.ImportError.unsupportedTrace }
    }

    private static func numbers(_ count: Int, _ scanner: CGPDFScannerRef) -> [CGFloat]? {
        var numbers = Array(repeating: CGFloat.zero, count: count)
        for index in numbers.indices.reversed() {
            guard CGPDFScannerPopNumber(scanner, &numbers[index]), numbers[index].isFinite else { return nil }
        }
        return numbers
    }

    private func setClip() {
        guard let rectangle else { return }
        graphics.clip = graphics.clip?.intersection(rectangle) ?? rectangle
    }

    private func appendPoint(_ scanner: CGPDFScannerRef, moving: Bool) {
        guard let values = Self.numbers(2, scanner) else { return }
        if moving && !path.isEmpty { validPolyline = false }
        path.append(CGPoint(x: values[0], y: values[1]).applying(graphics.transform))
    }

    private func stroke() {
        defer { clearPath() }
        guard validPolyline, path.count >= 2, let bounds = graphics.clip, !bounds.isInfinite,
              bounds.width > 100, bounds.height > 20,
              zip(path.dropFirst(), path).allSatisfy({ $0.x > $1.x }) else { return }

        if let index = strips.firstIndex(where: { $0.bounds == bounds }) {
            guard let last = strips[index].points.last, let first = path.first,
                  abs(last.x - first.x) < 0.002, abs(last.y - first.y) < 0.002 else {
                return
            }
            strips[index].points.append(contentsOf: path.dropFirst())
        } else if path.count > 24 {
            // Short strokes can finish a trace but cannot identify one by themselves.
            strips.append(Strip(bounds: bounds, points: path))
        }
    }

    private func clearPath() {
        path.removeAll(keepingCapacity: true)
        rectangle = nil
        validPolyline = true
    }
}

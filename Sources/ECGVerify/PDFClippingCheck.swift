import CoreGraphics
import CoreText
import ECGCore
import Foundation

/// Synthetic strip. The path has real PDF clipping, so the reader exercises the same
/// graphics operators and physical calibration as a watch export without a patient file.
private func stripPDF(discontinuous: Bool = false, entirelyHidden: Bool = false) throws -> Data {
    let data = NSMutableData()
    var media = CGRect(x: 0, y: 0, width: 500, height: 300)
    guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &media, nil) else {
        throw VerificationFailure(message: "无法生成测试条带。")
    }
    context.beginPDFPage(nil)
    context.textPosition = CGPoint(x: 20, y: 220)
    let text = NSAttributedString(string: "Lead I   25 mm/s   10 mm/mV   512 Hz", attributes: [
        NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 11, nil)
    ])
    CTLineDraw(CTLineCreateWithAttributedString(text), context)
    let speed = 25 * 72.0 / 25.4
    let rect = CGRect(x: 30, y: 60, width: speed * 5, height: 84)
    context.clip(to: rect)
    for i in 0..<2560 {
        if discontinuous && i == 1150 { continue }
        var y = rect.midY
        if entirelyHidden || i == 1200 { y = rect.maxY + 3 }
        else if i == 1800 { y = rect.minY - 3 }
        let p = CGPoint(x: rect.minX + Double(i) * speed / 512, y: y)
        if i == 0 { context.move(to: p) } else { context.addLine(to: p) }
    }
    context.strokePath()
    context.endPDFPage()
    context.closePDF()
    return data as Data
}

func verifyPDFClipping() throws {
    let trace = try WatchPDF.read(stripPDF())
    guard let row = trace.rows.first else { throw VerificationFailure(message: "缺少测试条带。") }
    try check(row.samples.count == 2560 && trace.duration == 5, "超出绘图区的采样点打断了时间轴。")
    try check(row.samples.filter(\.clippedInPDF).count == 2, "局部裁切标记不正确。")
    for (i, sign) in [(1200, 1.0), (1800, -1.0)] {
        let s = row.samples[i]
        try check(s.clippedInPDF && abs(s.time - Double(i) / 512) < 0.0001, "超界点的原始时间有误。")
        try check(abs(s.millivolts - sign * 42 / (10 * 72 / 25.4)) < 0.0001, "未按正负边界显示。")
    }
    for invalid in [try stripPDF(discontinuous: true), try stripPDF(entirelyHidden: true)] {
        do {
            _ = try WatchPDF.read(invalid)
            throw VerificationFailure(message: "接受了时间不连续或整段不可见的条带。")
        } catch WatchPDF.ImportError.unsupportedTrace {}
    }
}

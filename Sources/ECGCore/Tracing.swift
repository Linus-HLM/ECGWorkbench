import Foundation
import CoreGraphics

public struct Sample: Sendable {
    public let time: Double
    public let millivolts: Double
    public internal(set) var clippedInPDF = false
}

public struct TraceRow: Identifiable, Sendable {
    public let id: Int
    public let start: Double
    public let end: Double
    public let samples: [Sample]
    public let plotBounds: CGRect

    public func sample(at time: Double) -> Sample? {
        guard let first = samples.first, let last = samples.last,
              time >= first.time, time <= last.time else { return nil }
        var lower = 0
        var upper = samples.count - 1
        while lower < upper {
            let mid = (lower + upper) / 2
            if samples[mid].time < time { lower = mid + 1 } else { upper = mid }
        }
        if lower > 0, abs(samples[lower - 1].time - time) < abs(samples[lower].time - time) {
            return samples[lower - 1]
        }
        return samples[lower]
    }
}

public struct Calibration: Sendable {
    public let millimetersPerSecond: Double
    public let millimetersPerMillivolt: Double
    public let sampleRate: Double
    public let lead: String

    func adjacentSamples(_ previous: Double, _ next: Double) -> Bool {
        let step = 1 / sampleRate
        return abs(next - previous - step) < 0.30 * step
    }
}

public struct Tracing: Sendable {
    public let calibration: Calibration
    public let rows: [TraceRow]
    public var watchReport: WatchReport? = nil
    public var duration: Double { rows.last?.end ?? 0 }
    public var clippingNote: String? {
        let count = rows.reduce(0) { sum, row in sum + row.samples.lazy.filter(\.clippedInPDF).count }
        guard count > 0 else { return nil }
        return "有 \(count) 个采样点超出 PDF 绘图区，按边界显示。相应峰幅无法从原图核实。"
    }

    public func row(at time: Double) -> TraceRow? {
        rows.first { time >= $0.start && time < $0.end }
    }

    public func sample(at time: Double) -> Sample? {
        row(at: time)?.sample(at: time)
    }
}

extension Tracing {
    /// A calibrated, uniformly sampled lead, also used by the independent waveform benchmark.
    package init(signal: [Double], sampleRate: Double) {
        let duration = Double(signal.count) / sampleRate
        calibration = Calibration(millimetersPerSecond: 25, millimetersPerMillivolt: 10,
                                  sampleRate: sampleRate, lead: "I 导联式")
        rows = [TraceRow(id: 0, start: 0, end: duration,
                         samples: signal.enumerated().map { Sample(time: Double($0.offset) / sampleRate, millivolts: $0.element) },
                         plotBounds: .zero)]
    }
}

public struct WatchReport: Sendable {
    public let classification: String
    public let averageRate: Int?

    static func read(_ pageText: String) -> Self? {
        let labels: [(String, String)] = [
            ("sinus rhythm|窦性心律|竇性心律", "窦性心律"),
            ("atrial fibrillation|afib|心房颤动|心房顫動|房颤|房顫", "心房颤动"),
            ("poor recording|记录不佳|記錄不佳", "记录质量不佳"),
            ("inconclusive|不确定|不確定|无定论|無定論", "结果不确定"),
            ("high heart rate|高心率|心率過高|心率过高", "心率偏高"),
            ("low heart rate|低心率|心率過低|心率过低", "心率偏低")
        ]
        // Match the report heading only. Explanatory text can mention diagnoses in the negative.
        for line in pageText.components(separatedBy: .newlines).prefix(18) {
            let heading = line.trimmingCharacters(in: .whitespaces)
            for (pattern, title) in labels {
                let anchored = "^(?:" + pattern + #")(?=$|\s*[—–:：·|,，(（-])"#
                guard heading.range(of: anchored, options: [.regularExpression, .caseInsensitive]) != nil else { continue }
                let rate = heading.range(of: #"[0-9]{2,3}(?=\s*(?:bpm|次/分|次／分))"#,
                                         options: [.regularExpression, .caseInsensitive]).flatMap { Int(heading[$0]) }
                return Self(classification: title, averageRate: rate)
            }
        }
        return nil
    }
}

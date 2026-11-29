import Foundation

public enum TraceQuality: String, Codable, Sendable {
    case usable, limited, unreadable
}

/// Times are picked from measured samples. Absent marks express an unresolved feature.
public struct WaveDelineation: Codable, Sendable {
    public var points: [Landmark: Double] = [:]
    public var reasons: [Metric: String] = [:]
    public var quality: TraceQuality = .usable
    public var usableR = false
    public var pWindowReadable = false
    public var negativeComplex: Bool?
    public var uprightP: Bool?
    public var qualityNote: String?
}

struct WaveDelineator {
    let samples: [Sample]
    let rate: Double
    private let smooth: [Double]
    private let wave: [Double]
    private let slope: [Double]
    private let residual: [Double]

    init(samples: [Sample], rate: Double) {
        self.samples = samples
        self.rate = rate
        let raw = samples.map(\.millivolts)
        let smooth = BeatCandidates.movingMean(raw, radius: max(1, Int(rate * 0.004)))
        self.smooth = smooth
        wave = BeatCandidates.movingMean(raw, radius: max(1, Int(rate * 0.010)))
        residual = zip(raw, smooth).map { abs($0 - $1) }
        let h = max(1, Int((rate * 0.006).rounded()))
        let edge = smooth.indices.map { i in abs(smooth[min(i+h, smooth.count-1)] - smooth[max(0, i-h)]) }
        slope = BeatCandidates.movingMean(edge, radius: max(1, Int(rate * 0.003)))
    }

    func describe(_ r: Int, previous: Int?, next: Int?, usualRR: Double) -> WaveDelineation {
        var estimate = WaveDelineation()
        estimate.points[.rPeak] = samples[r].time
        let neighborhood = span(r, -0.34, 0.42)
        // Apply this to every return path, preserving any stronger quality limitation.
        func reviewed(_ initial: WaveDelineation) -> WaveDelineation {
            guard samples[neighborhood].contains(where: \.clippedInPDF) else { return initial }
            var result = initial
            if result.quality == .usable { result.quality = .limited }
            let note = "此搏附近的波形超出 PDF 绘图区，峰幅和形态需复核。"
            result.qualityNote = [result.qualityNote, note].compactMap { $0 }.joined(separator: " ")
            for point in Landmark.allCases where point != .rPeak {
                if let t = result.points[point], samples[neighborhood].contains(where: { $0.time == t && $0.clippedInPDF }) {
                    result.points[point] = nil
                    for metric in [Metric.pr, .qrs, .qt] {
                        if let ends = metric.endpoints, ends.0 == point || ends.1 == point { result.reasons[metric] = note }
                    }
                }
            }
            return result
        }
        let baseline = neighborhood.filter { abs($0 - r) > n(0.10) }
        let noise = max(0.0012, quantile(baseline.map { residual[$0] }, 0.80))
        let qrs = span(r, -0.085, 0.085)
        let amplitude = (smooth[qrs].max() ?? 0) - (smooth[qrs].min() ?? 0)
        guard amplitude > max(0.048, 10 * noise), qrs.count >= n(0.10) else {
            estimate.quality = .unreadable
            estimate.qualityNote = "局部信噪比过低，主波位置不可靠。"
            for metric in [Metric.pr, .qrs, .qt] { estimate.reasons[metric] = estimate.qualityNote }
            return reviewed(estimate)
        }
        estimate.usableR = true

        let baselineSlope = quantile(baseline.map { slope[$0] }, 0.35)
        guard let bounds = qrsBounds(at: r, background: baselineSlope, noise: noise) else {
            estimate.quality = .limited
            estimate.qualityNote = "QRS 边界与背景活动难以分开。"
            for metric in [Metric.qrs, .pr, .qt] { estimate.reasons[metric] = estimate.qualityNote }
            return reviewed(estimate)
        }
        estimate.points[.qrsOnset] = samples[bounds.lowerBound].time
        estimate.points[.qrsEnd] = samples[bounds.upperBound].time
        estimate.negativeComplex = smooth[r] < (smooth[bounds.lowerBound] + smooth[bounds.upperBound]) * 0.5

        let before = previous.map { Double(r - $0) / rate } ?? usualRR
        let after = next.map { Double($0 - r) / rate } ?? usualRR
        let pLeft = max(previous.map { $0 + n(min(0.52, before * 0.52)) } ?? 0,
                        bounds.lowerBound - n(min(0.35, before * 0.43)))
        let pRight = bounds.lowerBound - n(0.014)
        let tLeft = bounds.upperBound + n(0.026)
        let tRight = min(next.map { $0 - n(min(0.16, after * 0.28)) } ?? samples.count - 1,
                         r + n(min(0.66, after * 0.74)))

        let p = slowWave(left: pLeft, right: pRight, kind: .p, noise: noise, qrsAmplitude: amplitude)
        estimate.pWindowReadable = p.readable
        if let peak = p.peak {
            estimate.points[.pPeak] = samples[peak].time
            estimate.uprightP = p.positive
        }
        if let onset = p.onset { estimate.points[.pOnset] = samples[onset].time }
        if p.onset == nil { estimate.reasons[.pr] = p.reason ?? "P 波起点不清。" }

        let t = slowWave(left: tLeft, right: tRight, kind: .t, noise: noise, qrsAmplitude: amplitude)
        if let peak = t.peak { estimate.points[.tPeak] = samples[peak].time }
        if let end = t.end { estimate.points[.tEnd] = samples[end].time }
        if t.end == nil { estimate.reasons[.qt] = t.reason ?? "T 波回归基线的位置不清。" }

        let flank = span(r, -0.32, 0.34).filter { abs($0 - r) > n(0.13) }
        let baselineSwing = quantile(flank.map { wave[$0] }, 0.90) - quantile(flank.map { wave[$0] }, 0.10)
        if noise > max(0.024, amplitude * 0.05) || baselineSwing > max(0.32, amplitude * 1.55) {
            estimate.quality = .limited
            estimate.qualityNote = "局部干扰或基线漂移，慢波描记受限。"
            for mark in [Landmark.pOnset, .pPeak, .tPeak, .tEnd] { estimate.points[mark] = nil }
            estimate.pWindowReadable = false
            estimate.uprightP = nil
            estimate.reasons[.pr] = estimate.qualityNote
            estimate.reasons[.qt] = estimate.qualityNote
        }
        return reviewed(estimate)
    }

    private func qrsBounds(at r: Int, background: Double, noise: Double) -> ClosedRange<Int>? {
        // Allow a full quiet interval beyond the end of a broad, asymmetric complex.
        let search = span(r, -0.22, 0.24)
        let center = span(r, -0.049, 0.049)
        guard let strongest = center.max(by: { slope[$0] < slope[$1] }) else { return nil }
        let height = slope[strongest]
        guard height > max(0.009, 2.8 * noise, 2.4 * background) else { return nil }
        let threshold = max(0.0022, background * 1.85, height * 0.055, noise * 1.65)
        let quiet = n(0.016)
        func boundary(_ direction: Int) -> Int? {
            var lastActive = strongest
            var position = strongest
            while search.contains(position) {
                if slope[position] >= threshold { lastActive = position }
                if abs(lastActive - position) >= quiet { return lastActive }
                position += direction
            }
            return nil
        }
        guard let left = boundary(-1), let right = boundary(1),
              left < r, r < right, (n(0.030)...n(0.26)).contains(right - left) else { return nil }
        return left...right
    }

    private enum WaveKind { case p, t }
    private struct SlowWave {
        var peak: Int?
        var onset: Int?
        var end: Int?
        var positive = true
        var readable = false
        var reason: String?
    }

    private func slowWave(left requestedLeft: Int, right requestedRight: Int, kind: WaveKind,
                          noise: Double, qrsAmplitude: Double) -> SlowWave {
        let isP = kind == .p
        let left = max(0, requestedLeft)
        let right = min(samples.count - 1, requestedRight)
        let name = isP ? "P" : "T"
        guard right - left >= n(isP ? 0.087 : 0.115) else {
            return SlowWave(reason: name + " 波观察窗不足。")
        }
        let edge = n(0.012)
        let low = quantile(Array(wave[left...(left + edge)]), 0.5)
        let high = quantile(Array(wave[(right - edge)...right]), 0.5)
        let drift = abs(high - low)
        let floor = max(isP ? 0.009 : 0.015, noise * (isP ? 4.2 : 4.8),
                        qrsAmplitude * (isP ? 0.018 : 0.028))
        let clean = noise < max(0.012, qrsAmplitude * 0.036)
            && drift < max(isP ? 0.095 : 0.16, qrsAmplitude * (isP ? 0.49 : 0.70))
        let residual = (left...right).map { index in
            wave[index] - (low + (high - low) * Double(index - left) / Double(right - left))
        }
        let pad = n(isP ? 0.018 : 0.022)
        let inner = pad..<(residual.count - pad)
        let peaks = inner.filter { i in
            let height = abs(residual[i])
            return height >= floor && height >= abs(residual[i - 1]) && height > abs(residual[i + 1])
        }.sorted { abs(residual[$0]) > abs(residual[$1]) }
        for p in peaks {
            let amplitude = abs(residual[p])
            let sign = residual[p] > 0 ? 1.0 : -1.0
            if isP && amplitude > max(0.27, qrsAmplitude * 0.62) { continue }
            if !clean && (drift > amplitude * 2.2 || amplitude < noise * 7) { continue }
            func crossing(fraction: Double, direction: Int) -> Int {
                var i = p
                while i > 0 && i < residual.count - 1 && sign * residual[i] > amplitude * fraction { i += direction }
                return i
            }
            let halfLeft = crossing(fraction: 0.50, direction: -1)
            let halfRight = crossing(fraction: 0.50, direction: 1)
            guard (n(isP ? 0.016 : 0.022)...n(isP ? 0.108 : 0.205)).contains(halfRight - halfLeft) else { continue }
            let foot = crossing(fraction: 0.10, direction: -1)
            let tail = crossing(fraction: 0.11, direction: 1)
            guard halfLeft >= n(0.006), halfRight <= residual.count - n(0.008),
                  tail - foot < n(isP ? 0.19 : 0.39) else { continue }
            // Comparable opposite extrema indicate a complex/biphasic slow wave. Its far edge
            // cannot be assigned to one lobe with this single-lead method.
            let ambiguous = peaks.contains { other in
                abs(other - p) > n(0.042) && sign * residual[other] < -amplitude * 0.62
            }
            var result = SlowWave(peak: p + left, positive: sign > 0, readable: clean)
            if ambiguous {
                result.reason = name + " 波呈多相形态，边界不确定。"
                return result
            }
            if foot > 1, requestedLeft >= 0 || foot > edge { result.onset = left + foot }
            if tail < residual.count - 2, requestedRight < samples.count || tail < residual.count - edge {
                // Intersect the steepest sustained downslope with the local baseline.
                let h = max(1, n(0.008))
                let a = max(p + 1, h)
                let b = min(tail, residual.count - h - 1)
                if a <= b {
                    let steep = (a...b).max { i, j in
                        sign * (residual[i-h] - residual[i+h]) < sign * (residual[j-h] - residual[j+h])
                    } ?? halfRight
                    let gradient = sign * (residual[steep-h] - residual[steep+h]) / Double(2 * h)
                    if gradient > 0 {
                        let intercept = steep + Int((sign * residual[steep] / gradient).rounded())
                        if intercept >= halfRight, intercept <= min(residual.count - 2, tail + n(0.025)) {
                            result.end = left + intercept
                        }
                    }
                }
            }
            return result
        }
        let quietWindow = clean && (residual.map(abs).max() ?? 0) < floor * 1.8
        return SlowWave(readable: quietWindow, reason: quietWindow ? "未检出可分辨的" + name + "波。" : name + "波形态或基线不清。")
    }

    private func n(_ seconds: Double) -> Int { max(1, Int((seconds * rate).rounded())) }
    private func span(_ index: Int, _ low: Double, _ high: Double) -> ClosedRange<Int> {
        max(0, index + Int((low * rate).rounded()))...min(samples.count - 1, index + Int((high * rate).rounded()))
    }

    private func quantile(_ values: [Double], _ fraction: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted[Int(Double(sorted.count - 1) * fraction)]
    }
}

import Foundation

public enum BeatCandidates {
    public static func propose(in tracing: Tracing) -> [Beat] {
        let rate = tracing.calibration.sampleRate
        var segments = [[Sample]]()
        for row in tracing.rows where !row.samples.isEmpty {
            if let last = segments.last?.last, let first = row.samples.first,
               tracing.calibration.adjacentSamples(last.time, first.time) {
                segments[segments.count - 1].append(contentsOf: row.samples)
            } else {
                segments.append(row.samples)
            }
        }
        return segments.flatMap { samples in
            let peaks = detect(samples: samples, rate: rate)
            let rr = zip(peaks.dropFirst(), peaks).map { Double($0 - $1) / rate }
            let typical = IntervalSummary(rr)?.median ?? 0.85
            let delineator = WaveDelineator(samples: samples, rate: rate)
            return peaks.indices.map { index in
                let r = peaks[index]
                var beat = Beat(candidate: samples[r].time)
                beat.automatic = delineator.describe(r, previous: index > 0 ? peaks[index-1] : nil,
                    next: index + 1 < peaks.count ? peaks[index+1] : nil, usualRR: typical)
                return beat
            }
        }
    }

    private static func detect(samples: [Sample], rate: Double) -> [Int] {
        let values = samples.map(\.millivolts)
        let narrow = max(1, Int(rate * 0.010))
        let broad = max(narrow + 1, Int(rate * 0.080))
        guard values.count > broad * 3 else { return [] }
        let shortAverage = movingMean(values, radius: narrow)
        let longAverage = movingMean(values, radius: broad)
        let filtered = zip(shortAverage, longAverage).map { $0 - $1 }
        // Derivative energy helps distinguish narrow complexes from baseline wander and T waves.
        let offset = max(1, Int(rate * 0.012))
        let slope = filtered.indices.map { index in
            let change = filtered[min(index + offset, filtered.count - 1)] - filtered[max(index - offset, 0)]
            return change * change
        }
        let energy = movingMean(slope, radius: max(1, Int(rate * 0.023))).map(sqrt)
        let sorted = energy.sorted()
        let threshold = max(0.015, sorted[Int(Double(sorted.count - 1) * 0.75)] * 2.7,
                            sorted[Int(Double(sorted.count - 1) * 0.96)] * 0.30)
        let separation = Int(rate * 0.245)
        let span = Int(rate * 0.060)
        var peaks = [Int]()
        for index in broad..<(energy.count - broad) {
            guard energy[index] >= threshold, energy[index] > energy[index - 1],
                  energy[index] >= energy[index + 1] else { continue }
            if let last = peaks.last, index - last < separation {
                if energy[index] > energy[last] { peaks[peaks.count - 1] = index }
            } else {
                peaks.append(index)
            }
        }

        return peaks.compactMap { center in
            let range = max(0, center - span)...min(filtered.count - 1, center + span)
            guard let positive = range.max(by: { filtered[$0] < filtered[$1] }),
                  let negative = range.min(by: { filtered[$0] < filtered[$1] }) else { return nil }
            let point = filtered[positive] >= abs(filtered[negative]) * 0.52 ? positive : negative
            return point
        }.sorted()
    }

    static func movingMean(_ samples: [Double], radius: Int) -> [Double] {
        var sums = [0.0]
        sums.reserveCapacity(samples.count + 1)
        for sample in samples { sums.append(sums[sums.count - 1] + sample) }
        return samples.indices.map { index in
            let low = max(0, index - radius)
            let high = min(samples.count, index + radius + 1)
            return (sums[high] - sums[low]) / Double(high - low)
        }
    }
}

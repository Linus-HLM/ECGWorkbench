import Foundation

public enum HRVMode: String, CaseIterable, Identifiable, Sendable {
    case screened = "筛选后"
    case all = "全部可测 RR"
    public var id: Self { self }
}

public enum HRVRhythmContext: Sendable {
    case likelySinus, uncertain, irregular, reportedAF, insufficient
}

public enum HRVExclusion: String, Sendable {
    case discarded = "人工排除心搏"
    case manualRR = "RR 已标为不可测"
    case unreliableR = "R 点定位不足"
    case gap = "采样中断"
    case premature = "涉及提前心搏"
    case morphology = "QRS 形态待复核"
    case quality = "局部信号质量受限"
}

public struct HRVInterval: Identifiable, Sendable {
    public let startBeat: Beat
    public let endBeat: Beat
    /// The one-based number of the first beat in the original review timeline.
    public let firstNumber: Int
    public let milliseconds: Double?
    public let exclusion: HRVExclusion?
    public let reviewBeat: Beat
    public var id: UUID { endBeat.id }
    public var statusText: String {
        guard let exclusion else { return "筛选保留" }
        if exclusion == .manualRR, let reason = endBeat.missing[.rr] { return "RR 不可测 · " + reason.title }
        let number = reviewBeat.id == startBeat.id ? firstNumber : firstNumber + 1
        return exclusion == .gap ? exclusion.rawValue : "第 \(number) 搏 · " + exclusion.rawValue
    }
    public func included(in mode: HRVMode) -> Bool {
        milliseconds != nil && (mode == .all || exclusion == nil)
    }
}

public struct HRVPair: Identifiable, Sendable {
    public let id: UUID
    public let previous: Double
    public let current: Double
    public var difference: Double { current - previous }
}

public struct HRVStatistics: Sendable {
    public let count: Int
    public let pairs: [HRVPair]
    public let totalSeconds: Double
    public let longestRunSeconds: Double
    public let mean, median, minimum, maximum: Double?
    public let q1, q3, sd, coefficientOfVariation: Double?
    public let rmssd, sdsd, p50, sd1, sd2: Double?
    public let count50: Int?

    init(intervals: [HRVInterval], mode: HRVMode) {
        var values = [Double]()
        var consecutive = [HRVPair]()
        var previous: Double?
        var run = 0.0, longest = 0.0
        for interval in intervals {
            guard interval.included(in: mode), let ms = interval.milliseconds else {
                previous = nil
                run = 0
                continue
            }
            values.append(ms)
            if let previous { consecutive.append(HRVPair(id: interval.id, previous: previous, current: ms)) }
            previous = ms
            run += ms
            longest = max(longest, run)
        }
        count = values.count
        pairs = consecutive
        totalSeconds = values.reduce(0, +) / 1_000
        longestRunSeconds = longest / 1_000
        let ordered = values.sorted()
        minimum = ordered.first
        maximum = ordered.last
        median = Self.quantile(ordered, at: 0.5)
        q1 = Self.quantile(ordered, at: 0.25)
        q3 = Self.quantile(ordered, at: 0.75)
        mean = Self.average(values)
        sd = Self.sampleSD(values)
        if let sd, let mean, mean > 0 { coefficientOfVariation = 100 * sd / mean }
        else { coefficientOfVariation = nil }

        let changes = consecutive.map(\.difference)
        rmssd = Self.average(changes.map { $0 * $0 }).map(sqrt)
        sdsd = Self.sampleSD(changes)
        // Reject floating-point jitter around exactly 50 ms in timestamps expressed in seconds.
        let above = changes.filter { abs($0) > 50 + 1e-7 }.count
        count50 = changes.isEmpty ? nil : above
        p50 = changes.isEmpty ? nil : 100 * Double(above) / Double(changes.count)
        let root2 = sqrt(2.0)
        sd1 = sdsd.map { $0 / root2 }
        sd2 = Self.sampleSD(consecutive.map { ($0.previous + $0.current) / root2 })
    }

    private static func average(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    private static func sampleSD(_ values: [Double]) -> Double? {
        guard values.count >= 2, let mean = average(values) else { return nil }
        let squared = values.reduce(0.0) { sum, value in sum + (value - mean) * (value - mean) }
        return sqrt(squared / Double(values.count - 1))
    }

    /// Linear interpolation between order statistics, with endpoints at ranks 0 and n−1.
    private static func quantile(_ ordered: [Double], at fraction: Double) -> Double? {
        guard !ordered.isEmpty else { return nil }
        let rank = Double(ordered.count - 1) * fraction
        let lower = Int(rank)
        return ordered[lower] + (rank - Double(lower)) * (ordered[Int(ceil(rank))] - ordered[lower])
    }
}

public struct HeartRateVariability: Sendable {
    public let intervals: [HRVInterval]
    public let screened, all: HRVStatistics
    public let context: HRVRhythmContext

    public func statistics(for mode: HRVMode) -> HRVStatistics { mode == .all ? all : screened }

    package init(tracing: Tracing, beats: [Beat], observations: [Observation], rhythm: RhythmPattern) {
        if tracing.watchReport?.classification == "心房颤动" {
            context = .reportedAF
        } else {
            switch rhythm {
            case .sinus, .sinusBradycardia, .sinusTachycardia: context = .likelySinus
            case .regular: context = .uncertain
            case .irregular: context = .irregular
            case .limited: context = .insufficient
            }
        }

        let ordered = beats.sorted { $0.anchor < $1.anchor }
        let spans = tracing.continuousSampleRanges
        let findings = Dictionary(grouping: observations, by: { $0.beat.id })
        let exclusions = ordered.map { beat -> HRVExclusion? in
            let kinds = Set((findings[beat.id] ?? []).map(\.kind))
            if !kinds.isDisjoint(with: [.pvc, .earlyWide, .premature]) { return .premature }
            if kinds.contains(.shape) { return .morphology }
            if !beat.verifiedR, let quality = beat.automatic?.quality, quality != .usable { return .quality }
            return nil
        }
        intervals = zip(ordered.indices, ordered.indices.dropFirst()).map { a, b in
            let start = ordered[a], end = ordered[b]
            let time: Double?
            let reason: HRVExclusion?
            var focus = end
            if start.discarded || end.discarded {
                time = nil
                reason = .discarded
                focus = end.discarded ? end : start
            } else if end.missing[.rr] != nil {
                time = nil
                reason = .manualRR
            } else if let left = start.rTime, let right = end.rTime, left < right {
                if spans.contains(where: { $0.contains(left) && $0.contains(right) }) {
                    time = (right - left) * 1_000
                    // A premature beat affects both its coupling interval and the following interval.
                    if exclusions[a] == .premature || (exclusions[a] != nil && exclusions[b] == nil) {
                        reason = exclusions[a]
                        focus = start
                    } else {
                        reason = exclusions[b]
                    }
                } else {
                    time = nil
                    reason = .gap
                }
            } else {
                time = nil
                reason = .unreliableR
                if start.rTime == nil { focus = start }
            }
            return HRVInterval(startBeat: start, endBeat: end, firstNumber: a + 1,
                               milliseconds: time, exclusion: reason, reviewBeat: focus)
        }
        screened = HRVStatistics(intervals: intervals, mode: .screened)
        all = HRVStatistics(intervals: intervals, mode: .all)
    }
}

extension Tracing {
    /// A printed line break is continuous only when its calibrated samples actually meet.
    var continuousSampleRanges: [ClosedRange<Double>] {
        var spans = [ClosedRange<Double>]()
        for row in rows {
            guard let first = row.samples.first?.time, let last = row.samples.last?.time else { continue }
            if let prior = spans.last, calibration.adjacentSamples(prior.upperBound, first) {
                spans[spans.count - 1] = prior.lowerBound...last
            } else {
                spans.append(first...last)
            }
        }
        return spans
    }
}

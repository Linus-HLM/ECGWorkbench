import Foundation

public enum Landmark: String, CaseIterable, Codable, Identifiable, Sendable {
    case pOnset, pPeak, qrsOnset, rPeak, qrsEnd, tPeak, tEnd
    public var id: Self { self }
    var order: Int { Self.allCases.firstIndex(of: self)! }
    public var label: String {
        switch self {
        case .pOnset: "P 起点"
        case .pPeak: "P 峰"
        case .qrsOnset: "QRS 起点"
        case .rPeak: "R 点"
        case .qrsEnd: "QRS 终点"
        case .tPeak: "T 峰"
        case .tEnd: "T 终点"
        }
    }
}

public enum Metric: String, CaseIterable, Codable, Identifiable, Sendable {
    case rr, pr, qrs, qt, qtc
    public var id: Self { self }
    public var title: String {
        switch self {
        case .rr: "RR 间期"
        case .pr: "PR 间期"
        case .qrs: "QRS 时限"
        case .qt: "QT 间期"
        case .qtc: "QTc"
        }
    }
    public var endpoints: (Landmark, Landmark)? {
        switch self {
        case .pr: (.pOnset, .qrsOnset)
        case .qrs: (.qrsOnset, .qrsEnd)
        case .qt: (.qrsOnset, .tEnd)
        default: nil
        }
    }
}

public enum QTFormula: String, CaseIterable, Codable, Identifiable, Sendable {
    case framingham = "Framingham"
    case fridericia = "Fridericia"
    case bazett = "Bazett"

    public var id: Self { self }
    public var expression: String {
        switch self {
        case .framingham: "QTc = QT + 154 × (1 − RR)"
        case .fridericia: "QTc = QT / ∛RR"
        case .bazett: "QTc = QT / √RR"
        }
    }

    public func corrected(qtMilliseconds: Double, rrMilliseconds: Double) -> Double? {
        guard qtMilliseconds.isFinite, rrMilliseconds.isFinite,
              qtMilliseconds > 0, rrMilliseconds > 0 else { return nil }
        let rr = rrMilliseconds / 1_000
        let corrected: Double
        switch self {
        case .framingham: corrected = qtMilliseconds + 154 * (1 - rr)
        case .fridericia: corrected = qtMilliseconds / cbrt(rr)
        case .bazett: corrected = qtMilliseconds / sqrt(rr)
        }
        return corrected.isFinite && corrected > 0 ? corrected : nil
    }
}

public enum MissingReason: String, CaseIterable, Codable, Identifiable, Sendable {
    case artifact, indistinct, partial, other
    public var id: Self { self }
    public var title: String {
        switch self {
        case .artifact: "基线漂移或干扰"
        case .indistinct: "波形端点无法辨认"
        case .partial: "波形超出记录范围"
        case .other: "人工标为无法测量"
        }
    }
}

public struct Beat: Codable, Identifiable, Sendable {
    public let id: UUID
    public let candidate: Double?
    public var landmarks: [Landmark: Double]
    public var automatic: WaveDelineation?
    public var verifiedR = false
    public var discarded = false
    public var missing = [Metric: MissingReason]()

    public init(candidate: Double?, manualTime: Double? = nil) {
        id = UUID()
        self.candidate = candidate
        self.landmarks = manualTime.map { [.rPeak: $0] } ?? [:]
        verifiedR = manualTime != nil
    }

    public var anchor: Double { landmarks[.rPeak] ?? automatic?.points[.rPeak] ?? candidate ?? 0 }
    public var rTime: Double? {
        guard !discarded, verifiedR || automatic?.usableR == true else { return nil }
        return anchor
    }

    /// Manual marks take precedence. An automatic point crossing a manually moved neighbor
    /// becomes unavailable until there is a consistent pair of endpoints.
    public func effective(_ landmark: Landmark) -> Double? {
        if let manual = landmarks[landmark] { return manual }
        if landmark == .rPeak && rTime == nil { return nil }
        guard let estimate = automatic?.points[landmark] else { return nil }
        for (kind, time) in landmarks where kind != landmark {
            if kind.order < landmark.order && time >= estimate { return nil }
            if kind.order > landmark.order && time <= estimate { return nil }
        }
        return estimate
    }

    public func point(_ landmark: Landmark) -> Double? {
        effective(landmark) ?? (landmark == .rPeak ? candidate : nil)
    }

    public mutating func set(_ landmark: Landmark, at time: Double) -> Bool {
        guard time.isFinite else { return false }
        let all = Landmark.allCases
        guard let index = all.firstIndex(of: landmark) else { return false }

        let previous = all[..<index].compactMap { $0 == .rPeak ? anchor : landmarks[$0] }.last
        let next = all[(index + 1)...].compactMap { $0 == .rPeak ? anchor : landmarks[$0] }.first
        guard previous.map({ time <= $0 }) != true, next.map({ time >= $0 }) != true else { return false }
        landmarks[landmark] = time
        if landmark == .rPeak {
            verifiedR = true
            missing[.rr] = nil
        }
        return true
    }
}

public struct ReviewSession: Codable, Sendable {
    public static let schemaVersion = 2
    public var version = schemaVersion
    public var formula: QTFormula = .framingham
    public var beats: [Beat]
    public var selectedBeat: UUID?

    public init(beats: [Beat]) {
        self.beats = beats
    }
    public init(automatic: [Beat], restoring saved: ReviewSession?) {
        self.init(beats: automatic)
        guard let saved else { return }
        formula = saved.formula
        selectedBeat = saved.selectedBeat
        var used = Set<Int>()
        var restored = [Beat]()
        // Reserve the closest matching candidate for existing edits and rejected detections first.
        let prior = saved.beats.sorted { a, b in
            let aEdited = a.verifiedR || a.discarded || !a.landmarks.isEmpty || !a.missing.isEmpty
            let bEdited = b.verifiedR || b.discarded || !b.landmarks.isEmpty || !b.missing.isEmpty
            return aEdited && !bEdited
        }
        for var beat in prior {
            let anchor = beat.candidate ?? beat.anchor
            let match = automatic.indices.filter { !used.contains($0) && abs(automatic[$0].anchor - anchor) <= 0.095 }
                .min { abs(automatic[$0].anchor - anchor) < abs(automatic[$1].anchor - anchor) }
            if let match {
                beat.automatic = automatic[match].automatic
                used.insert(match)
                restored.append(beat)
            } else if beat.verifiedR || beat.discarded || !beat.landmarks.isEmpty || !beat.missing.isEmpty {
                beat.automatic = nil
                restored.append(beat)
            }
        }
        restored.append(contentsOf: automatic.indices.filter { !used.contains($0) }.map { automatic[$0] })
        beats = restored.sorted { $0.anchor < $1.anchor }
    }

}

public struct IntervalSummary: Sendable {
    public let median: Double
    public let minimum: Double
    public let maximum: Double
    public let count: Int

    public init?(_ values: [Double]) {
        let sorted = values.sorted()
        guard let minimum = sorted.first, let maximum = sorted.last else { return nil }
        let middle = sorted.count / 2
        median = sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
        self.minimum = minimum
        self.maximum = maximum
        count = sorted.count
    }
}

public struct BeatResult: Identifiable, Sendable {
    public let beat: Beat
    public var id: UUID { beat.id }
    public var values = [Metric: Double]()
    public var notes = [Metric: String]()
    public var originalValues = [Metric: Double]()
    public var automaticRR: Double? { originalValues[.rr] }
}

public struct Observation: Identifiable, Sendable {
    public enum Kind: String, Sendable {
        case rr = "RR 变化"
        case p = "P–QRS 对应待辨"
        case shape = "QRS 形态"
        case quality = "测量质量"
        case qrsWide = "QRS 时限增宽"
        case prShort = "PR 间期偏短"
        case prLong = "PR 间期延长"
        case qtcLong = "QTc 达延长界值"
        case earlyWide = "提前宽 QRS 心搏"
        case premature = "提前心搏"
        case pvc = "疑似室性期前收缩"
    }

    public let kind: Kind
    public let beat: Beat
    public let detail: String
    public var id: String { beat.id.uuidString + kind.rawValue }
}

public struct BeatShape: Identifiable, Sendable {
    public let id: UUID
    public let normalized: [Double]
    public let correlation: Double?
}

public struct ReviewAnalysis: Sendable {
    public let results: [BeatResult]
    public let observations: [Observation]
    public let shapes: [BeatShape]
    public let referenceShape: [Double]?
    public let interpretation: RhythmInterpretation
    public let bpm: Double?
    public let originalBPM: Double?
    public let rrVariation: Double?
    public let heartRateVariability: HeartRateVariability
    public let summaries: [Metric: IntervalSummary]

    public init(tracing: Tracing, session: ReviewSession) {
        let beats = session.beats.filter { !$0.discarded }.sorted { $0.anchor < $1.anchor }
        let originals = Self.automaticMeasurements(in: session)
        var results = [BeatResult]()
        for (index, beat) in beats.enumerated() {
            var result = BeatResult(beat: beat)
            let previous = index > 0 ? beats[index - 1] : nil
            result.originalValues = originals[beat.id] ?? [:]
            if let reason = beat.missing[.rr] {
                result.notes[.rr] = reason.title
            } else if index == 0 {
                result.notes[.rr] = "首搏没有前一搏。"
            } else if let first = previous?.rTime, let second = beat.rTime, first < second {
                result.values[.rr] = (second - first) * 1_000
            } else {
                result.notes[.rr] = "相邻 R 点中有一处无法可靠定位。"
            }

            for metric in [Metric.pr, .qrs, .qt] {
                if let reason = beat.missing[metric] {
                    result.notes[metric] = reason.title
                } else if let (start, end) = metric.endpoints,
                          let first = beat.effective(start), let second = beat.effective(end), first < second {
                    result.values[metric] = (second - first) * 1_000
                } else if let (start, end) = metric.endpoints {
                    let absent = [start, end].filter { beat.effective($0) == nil }.map(\.label).joined(separator: "、")
                    result.notes[metric] = beat.automatic?.reasons[metric] ?? (absent + "定位不足。")
                }
            }
            results.append(result)
        }

        for index in results.indices {
            if let reason = results[index].beat.missing[.qtc] {
                results[index].notes[.qtc] = reason.title
                continue
            }
            guard let qt = results[index].values[.qt] else {
                results[index].notes[.qtc] = results[index].notes[.qt]
                continue
            }
            let rr = results[index].values[.rr]
            let neighbors = [index - 1, index + 1].filter { results.indices.contains($0) }
                .compactMap { results[$0].values[.rr] }
            guard let rr, !neighbors.isEmpty else {
                results[index].notes[.qtc] = "缺少连续可测的前 RR 或相邻 RR。"
                continue
            }
            guard neighbors.allSatisfy({ abs($0 - rr) / rr <= 0.20 }) else {
                results[index].notes[.qtc] = "相邻 RR 波动较大，暂不校正。"
                continue
            }
            if let corrected = session.formula.corrected(qtMilliseconds: qt, rrMilliseconds: rr) {
                results[index].values[.qtc] = corrected
            } else {
                results[index].notes[.qtc] = "按当前公式无法计算 QTc。"
            }
        }

        self.results = results
        summaries = Dictionary(uniqueKeysWithValues: Metric.allCases.compactMap { metric in
            IntervalSummary(results.compactMap { $0.values[metric] }).map { (metric, $0) }
        })
        let rr = results.compactMap { $0.values[.rr] }
        bpm = Self.rate(rr)
        originalBPM = Self.rate(originals.values.compactMap { $0[.rr] })
        if rr.count >= 3, let median = IntervalSummary(rr)?.median {
            let difference = rr.map { abs($0 - median) }
            rrVariation = IntervalSummary(difference).map { $0.median / median }
        } else {
            rrVariation = nil
        }

        let shapeResult = Self.analyzeShapes(tracing: tracing, beats: beats)
        shapes = shapeResult.0
        referenceShape = shapeResult.1
        interpretation = RhythmInterpretation(results: results, shapes: shapes, tracing: tracing, bpm: bpm, formula: session.formula)
        observations = interpretation.events
        heartRateVariability = HeartRateVariability(tracing: tracing, beats: session.beats,
            observations: interpretation.events, rhythm: interpretation.rhythm)
    }

    /// Reconstruct the detector's measurements on the complete original sequence, including
    /// subsequently excluded beats. Moving or adding a manual beat cannot change these values.
    private static func automaticMeasurements(in session: ReviewSession) -> [UUID: [Metric: Double]] {
        let detections = session.beats.compactMap { beat -> (id: UUID, wave: WaveDelineation, time: Double)? in
            guard let wave = beat.automatic, let time = wave.points[.rPeak] else { return nil }
            return (beat.id, wave, time)
        }.sorted { $0.time < $1.time }
        var original = Array(repeating: [Metric: Double](), count: detections.count)
        for (i, detection) in detections.enumerated() {
            let points = detection.wave.points
            if i > 0, detection.wave.usableR, detections[i-1].wave.usableR {
                original[i][.rr] = (detection.time - detections[i-1].time) * 1_000
            }
            for metric in [Metric.pr, .qrs, .qt] {
                if let (a, b) = metric.endpoints, let start = points[a], let end = points[b], end > start {
                    original[i][metric] = (end - start) * 1_000
                }
            }
        }
        for i in original.indices {
            guard let qt = original[i][.qt], let rr = original[i][.rr] else { continue }
            let neighbors = [i-1, i+1].filter { original.indices.contains($0) }.compactMap { original[$0][.rr] }
            if !neighbors.isEmpty, neighbors.allSatisfy({ abs($0 - rr) / rr <= 0.20 }) {
                original[i][.qtc] = session.formula.corrected(qtMilliseconds: qt, rrMilliseconds: rr)
            }
        }
        return Dictionary(uniqueKeysWithValues: zip(detections.map(\.id), original))
    }

    private static func rate(_ intervals: [Double]) -> Double? {
        guard !intervals.isEmpty else { return nil }
        return 60_000 / (intervals.reduce(0, +) / Double(intervals.count))
    }

    private static func analyzeShapes(tracing: Tracing, beats: [Beat]) -> ([BeatShape], [Double]?) {
        let windows: [(UUID, [Double])] = beats.compactMap { beat in
            guard let anchor = beat.rTime,
                  beat.missing[.qrs] == nil else { return nil }
            let points = (0...50).compactMap { offset in
                tracing.sample(at: anchor - 0.05 + Double(offset) * 0.002)
            }
            guard points.count == 51, !points.contains(where: \.clippedInPDF) else { return nil }
            let values = points.map(\.millivolts)
            guard let low = values.min(), let high = values.max(),
                  high - low > 0.04 else { return nil }
            let mean = values.reduce(0, +) / Double(values.count)
            let centered = values.map { $0 - mean }
            let norm = sqrt(centered.reduce(0) { $0 + $1 * $1 })
            return (beat.id, centered.map { $0 / norm })
        }

        guard windows.count >= 4 else {
            return (windows.map { BeatShape(id: $0.0, normalized: $0.1, correlation: nil) }, nil)
        }
        let reference: [Double] = (0...50).map { index in
            IntervalSummary(windows.map { $0.1[index] })?.median ?? 0
        }
        let norm = sqrt(reference.reduce(0) { $0 + $1 * $1 })
        let shapes = windows.map { id, window in
            let dot = zip(reference, window).reduce(0) { $0 + $1.0 * $1.1 }
            return BeatShape(id: id, normalized: window, correlation: norm > 0 ? dot / norm : nil)
        }
        return (shapes, reference)
    }

}

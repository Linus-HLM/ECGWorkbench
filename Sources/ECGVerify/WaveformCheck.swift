import ECGCore
import Foundation

private struct Excerpt: Decodable {
    let id: Int
    let rate: Double
    let samples: [Double]
}

private struct MeasuredBeat: Encodable {
    let points: [String: Double]
    let metrics: [String: Double]
    let readablePWindow: Bool
    let findings: [String]
    let readableR: Bool
}

private struct ExcerptResult: Encodable {
    let id: Int
    let beats: [MeasuredBeat]
    let rhythm: String
    let pvc: Int
}

func evaluateSignalStream() throws {
    while let line = readLine() {
        let excerpt = try JSONDecoder().decode(Excerpt.self, from: Data(line.utf8))
        try check((100...2_000).contains(excerpt.rate) && !excerpt.samples.isEmpty, "输入信号或采样率无效。")
        let tracing = Tracing(signal: excerpt.samples, sampleRate: excerpt.rate)
        let analysis = ReviewAnalysis(tracing: tracing, session: ReviewSession(beats: BeatCandidates.propose(in: tracing)))
        let beats = analysis.results.map { result in
            let points = Dictionary(uniqueKeysWithValues: Landmark.allCases.compactMap { point in
                result.beat.effective(point).map { (point.rawValue, $0) }
            })
            let metrics = Dictionary(uniqueKeysWithValues: result.values.map { ($0.key.rawValue, $0.value) })
            return MeasuredBeat(points: points, metrics: metrics, readablePWindow: result.beat.automatic?.pWindowReadable ?? false,
                findings: analysis.observations.filter { $0.beat.id == result.id }.map { $0.kind.rawValue }, readableR: result.beat.rTime != nil)
        }
        let output = ExcerptResult(id: excerpt.id, beats: beats, rhythm: analysis.interpretation.rhythm.rawValue,
                                   pvc: analysis.interpretation.pvcCount)
        FileHandle.standardOutput.write(try JSONEncoder().encode(output))
        FileHandle.standardOutput.write(Data([10]))
    }
}

func checkRhythmExamples() throws {
    let rate = 500.0
    enum Example: CaseIterable { case sinus, pvc, prematureNarrow, noP, flat, noise }
    func gaussian(_ t: Double, _ center: Double, _ width: Double, _ magnitude: Double) -> Double {
        let delta = (t - center) / width
        return magnitude * exp(-0.5 * delta * delta)
    }
    for example in Example.allCases {
        var signal = Array(repeating: 0.0, count: 6_000)
        if example != .flat && example != .noise {
            for index in 1...11 {
                let early = (example == .pvc || example == .prematureNarrow) && index == 6
                let center = Double(index) - (early ? 0.32 : 0)
                let ventricular = early && example == .pvc
                let left = max(0, Int((center - 0.40) * rate))
                let right = min(signal.count - 1, Int((center + 0.60) * rate))
                for n in left...right {
                    let t = Double(n) / rate - center
                    if !ventricular && example != .noP { signal[n] += gaussian(t, -0.155, 0.024, 0.10) }
                    if ventricular {
                        signal[n] += gaussian(t, -0.036, 0.021, 0.50) + gaussian(t, 0.021, 0.040, -1.12)
                    } else {
                        signal[n] += gaussian(t, -0.021, 0.009, -0.16) + gaussian(t, 0, 0.010, 0.90)
                            + gaussian(t, 0.026, 0.009, -0.24)
                    }
                    signal[n] += gaussian(t, 0.278, 0.045, ventricular ? -0.25 : 0.25)
                }
            }
        } else if example == .noise {
            var state: UInt64 = 42
            for n in signal.indices {
                state = state &* 6_364_136_223_846_793_005 &+ 1
                signal[n] = (Double(state >> 32) / Double(UInt32.max) - 0.5) * 0.6
            }
        }
        let tracing = Tracing(signal: signal, sampleRate: rate)
        let analysis = ReviewAnalysis(tracing: tracing, session: ReviewSession(beats: BeatCandidates.propose(in: tracing)))
        let classification = analysis.interpretation
        switch example {
        case .sinus:
            try check(classification.rhythm == .sinus && classification.pvcCount == 0, "规则窦性合成信号初读异常。")
            try check(Metric.allCases.allSatisfy { analysis.summaries[$0] != nil }, "自动测量缺失。")
        case .pvc:
            try check(classification.pvcCount == 1, "未正确定位合成的宽大、提前、伴代偿间歇的心搏。")
        case .prematureNarrow:
            try check(classification.pvcCount == 0 && classification.events.contains { $0.kind == .premature },
                      "提前的窄 QRS 心搏分类错误。")
        case .noP:
            try check(classification.rhythm == .regular && analysis.summaries[.pr] == nil,
                      "无 P 波的规则记录被赋予 PR 或窦性初读。")
        case .flat, .noise:
            try check(classification.rhythm == .limited && classification.pvcCount == 0, "低信息输入产生节律分类。")
        }
    }
}

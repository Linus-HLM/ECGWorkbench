import Foundation

public enum RhythmPattern: String, Sendable {
    case sinus = "窦性心律可能"
    case sinusBradycardia = "窦性心动过缓可能"
    case sinusTachycardia = "窦性心动过速可能"
    case regular = "节律较规则，起源待定"
    case irregular = "节律不规则，起源待定"
    case limited = "信号不足，节律待定"
}

public struct RhythmInterpretation: Sendable {
    public let rhythm: RhythmPattern
    public let evidence: String
    public let usableBeats: Int
    public let precedingPWaves: Int
    public let events: [Observation]
    public let pvcCount: Int

    init(results: [BeatResult], shapes: [BeatShape], tracing: Tracing, bpm: Double?, formula: QTFormula) {
        let shapeByID = Dictionary(uniqueKeysWithValues: shapes.map { ($0.id, $0) })
        var findings = [Observation]()
        var premature = Set<Int>()
        var suspectedPVC = 0
        for (index, result) in results.enumerated() {
            let beat = result.beat
            let quality = beat.automatic?.quality
            if quality != .usable || !beat.missing.isEmpty {
                let reasons = Metric.allCases.compactMap { m in beat.missing[m].map { m.title + " · " + $0.title } }
                if let reason = reasons.first ?? beat.automatic?.qualityNote {
                    findings.append(Observation(kind: .quality, beat: beat, detail: reason))
                }
            }
            guard beat.rTime != nil else { continue }
            let match = shapeByID[beat.id]?.correlation
            let local = Self.localRR(near: index, in: results)
            if let baseline = local, let interval = result.values[.rr], interval < 0.81 * baseline {
                premature.insert(index)
                let following = index + 1 < results.count ? results[index+1].values[.rr] : nil
                let broad = (result.values[.qrs] ?? 0) >= 120
                let typicalWidth = IntervalSummary(results.enumerated().compactMap { $0.offset != index ? $0.element.values[.qrs] : nil })?.median
                let altered = (match.map { $0 < 0.82 } ?? false) || (typicalWidth.map { (result.values[.qrs] ?? 0) > 1.40 * $0 } ?? false)
                let pause = following.map { $0 > 1.12 * baseline && (1.74...2.26).contains((interval + $0) / baseline) } ?? false
                let evaluableP = beat.automatic?.pWindowReadable == true && beat.missing[.pr] != .artifact
                    && beat.missing[.pr] != .indistinct
                let noPrecedingP = evaluableP && beat.point(.pPeak) == nil && beat.point(.pOnset) == nil
                let timing = "联律间期 \(Int(interval.rounded())) ms，局部 RR 中位数 \(Int(baseline.rounded())) ms。"
                let width = result.values[.qrs] ?? 0
                let markedChange = width >= 145 && (typicalWidth.map { width > 1.55 * $0 } ?? false)
                    && (match.map { $0 < 0.65 } ?? false)
                let interpolated = following.map { (0.78...1.24).contains((interval + $0) / baseline) } ?? false
                if quality == .usable, broad, altered, beat.missing[.qrs] == nil,
                   (noPrecedingP && pause || markedChange && (pause || interpolated)) {
                    suspectedPVC += 1
                    let width = Int((result.values[.qrs] ?? 0).rounded())
                    findings.append(Observation(kind: .pvc, beat: beat, detail: timing
                        + "QRS \(width) ms，与主导形态不同。" + (noPrecedingP ? "前段未见明确 P 波。" : "P 波与本搏的关系待核。")
                        + (pause ? "后续间歇支持代偿。" : "前后两个间期之和接近基础 RR，呈插入性时序。")))
                } else if quality == .usable {
                    if broad {
                        var detail = timing + "QRS " + String(Int(width.rounded())) + " ms。"
                        if altered { detail += "与主导形态不同。" }
                        if pause, let following { detail += "后续 RR " + String(Int(following.rounded())) + " ms，时序符合代偿间歇。" }
                        detail += "需鉴别室性期前收缩与伴差异性传导的室上性期前收缩。"
                        findings.append(Observation(kind: .earlyWide, beat: beat, detail: detail))
                    } else {
                        findings.append(Observation(kind: .premature, beat: beat, detail: timing + "本搏提前出现，起源待定。"))
                    }
                }
            } else if index > 0, let rr = result.values[.rr], let previous = results[index-1].values[.rr],
                      abs(rr - previous) / previous > 0.20, quality == .usable {
                findings.append(Observation(kind: .rr, beat: beat,
                    detail: "连续 RR 为 \(Int(previous.rounded())) 与 \(Int(rr.rounded())) ms。"))
            }
            if let correlation = match, correlation < 0.72, !premature.contains(index), quality == .usable {
                findings.append(Observation(kind: .shape, beat: beat, detail: "与本段记录的中位 QRS 形态差异明显，可在叠加图中对照。"))
            }
            guard quality == .usable || !beat.landmarks.isEmpty else { continue }
            if !premature.contains(index), beat.automatic?.pWindowReadable == true,
               beat.effective(.pPeak) == nil, result.values[.pr] == nil, beat.missing[.pr] == nil {
                findings.append(Observation(kind: .p, beat: beat, detail: "可观察的 QRS 前段未找到清楚的 P 波，无法确认本搏 P–QRS 对应或测量 PR。"))
            }
            if let pr = result.values[.pr], !(120...200).contains(pr) {
                findings.append(Observation(kind: pr < 120 ? .prShort : .prLong, beat: beat,
                    detail: "PR \(Int(pr.rounded())) ms，超出成人常规参考 120–200 ms。"))
            }
            if let qrs = result.values[.qrs], qrs >= 120, !premature.contains(index) {
                findings.append(Observation(kind: .qrsWide, beat: beat,
                    detail: "QRS \(Int(qrs.rounded())) ms，达到成人宽 QRS 参考界值 120 ms。请核对 QRS 起点与终点。"))
            }
            if let qtc = result.values[.qtc], qtc >= 460, formula == .framingham,
               let qrs = result.values[.qrs], qrs < 120 {
                findings.append(Observation(kind: .qtcLong, beat: beat,
                    detail: "QTc \(Int(qtc.rounded())) ms，达到成人男女常用的延长参考界值，请复核 T 终点。"))
            }
        }
        pvcCount = suspectedPVC
        events = findings.sorted { a, b in
            if a.kind.priority != b.kind.priority { return a.kind.priority < b.kind.priority }
            if a.kind != b.kind { return a.kind.rawValue < b.kind.rawValue }
            return a.beat.anchor < b.beat.anchor
        }
        usableBeats = results.filter { $0.beat.rTime != nil }.count
        let baseline = results.indices.filter { !premature.contains($0) && results[$0].beat.rTime != nil }
        let visibleP = baseline.filter { results[$0].values[.pr] != nil && results[$0].beat.point(.pPeak) != nil }
        precedingPWaves = visibleP.count
        let rr = baseline.filter { !premature.contains($0 - 1) }.compactMap { results[$0].values[.rr] }
        let good = results.filter { $0.beat.automatic?.quality == .usable || $0.beat.verifiedR }.count
        let extent = (results.last?.beat.anchor ?? 0) - (results.first?.beat.anchor ?? 0)
        guard let medianRR = IntervalSummary(rr)?.median, let bpm, rr.count >= 4, baseline.count >= 5,
              extent >= min(6, tracing.duration * 0.6), extent >= tracing.duration * 0.65,
              Double(good) >= 0.65 * Double(results.count) else {
            rhythm = .limited
            evidence = "连续可分析的心搏或可辨认的波形不足，无法确定这一段的主导节律。"
            return
        }
        let stableRR = rr.filter { abs($0 - medianRR) < medianRR * 0.16 }.count
        let regular = Double(stableRR) >= Double(rr.count) * 0.82
        let pr = visibleP.compactMap { results[$0].values[.pr] }
        let medianPR = IntervalSummary(pr)?.median ?? 0
        let coherentP = visibleP.filter { i in
            let beat = results[i].beat
            guard let pr = results[i].values[.pr], abs(pr - medianPR) <= max(22, medianPR * 0.18) else { return false }
            if beat.landmarks[.pPeak] != nil || beat.landmarks[.pOnset] != nil,
               let peak = beat.point(.pPeak).flatMap(tracing.sample), let start = beat.point(.pOnset).flatMap(tracing.sample) {
                return peak.millivolts - start.millivolts > 0.003
            }
            return beat.automatic?.uprightP == true
        }.count
        let supportsSinus = regular && tracing.calibration.lead == "I 导联式" && coherentP >= 4
            && Double(coherentP) >= 0.76 * Double(baseline.count)
            && Double(premature.count) <= 0.22 * Double(results.count)
        if supportsSinus {
            let underlyingRate = premature.isEmpty ? bpm : 60_000 / medianRR
            rhythm = underlyingRate < 60 - 1e-7 ? .sinusBradycardia : (underlyingRate > 100 + 1e-7 ? .sinusTachycardia : .sinus)
            evidence = "主导节律的 \(coherentP)/\(baseline.count) 搏在 QRS 前可见同向直立 P 波，PR 较一致，RR 较规则。"
        } else if regular {
            rhythm = .regular
            evidence = "主导 RR 较规则。\(visibleP.count)/\(baseline.count) 搏可稳定测得 PR，单导联证据不足以确定窦性起源。"
        } else {
            rhythm = .irregular
            evidence = "主导 RR 的离散较大，\(visibleP.count)/\(baseline.count) 搏可稳定测得 PR，可结合逐搏波形复核。"
        }
    }

    private static func localRR(near index: Int, in results: [BeatResult]) -> Double? {
        let first = max(0, index - 5)
        let last = min(results.count - 1, index + 5)
        let values = (first...last).filter { $0 != index && $0 != index + 1 }.compactMap { results[$0].values[.rr] }
        guard values.count >= 3, let median = IntervalSummary(values)?.median else { return nil }
        let close = values.filter { abs($0 - median) < 0.17 * median }
        return Double(close.count) >= 0.65 * Double(values.count) ? median : nil
    }
}

public extension Observation.Kind {
    var priority: Int {
        switch self {
        case .pvc: 0
        case .earlyWide: 1
        case .premature: 2
        case .qrsWide, .prLong, .prShort, .qtcLong: 3
        case .shape: 4
        case .rr: 5
        case .quality: 7
        case .p: 6
        }
    }
}

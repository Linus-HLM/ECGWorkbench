import Foundation

/// All beat numbers follow the original timeline, including explicitly excluded beats.
public struct ReviewEvidence: Sendable {
    public let text: String
    public let fingerprint: String
    public let beatCount: Int
    public let duration: Double
    public let suspectedPVCCount: Int
    public let healthScore: Double?

    public init(tracing: Tracing, session: ReviewSession, analysis: ReviewAnalysis, profile: PersonalProfile, recordKey: String, question: String) {
        let health = CardiovascularHealth(profile)
        suspectedPVCCount = analysis.interpretation.pvcCount
        healthScore = health.total
        let c = tracing.calibration
        var lines = [
            "单导联记录 \(c.lead)，\(Self.n(tracing.duration)) s，\(Self.n(c.sampleRate)) Hz，走纸 \(Self.n(c.millimetersPerSecond)) mm/s，增益 \(Self.n(c.millimetersPerMillivolt)) mm/mV。",
            "Apple PDF 印刷结论：" + (tracing.watchReport?.classification ?? "未识别") + "，印刷心率 " + (tracing.watchReport?.averageRate.map(String.init) ?? "缺失") + " bpm。",
            "本机规则初读：" + analysis.interpretation.rhythm.rawValue + "。证据：" + analysis.interpretation.evidence,
            "本机平均心率 \(Self.n(analysis.bpm)) bpm，可靠定位 \(analysis.interpretation.usableBeats) 搏；前置 P 可辨 \(analysis.interpretation.precedingPWaves) 搏。QTc 公式 \(session.formula.rawValue)。",
            "本机达到“疑似室性期前收缩”规则组合的心搏数：\(suspectedPVCCount)。" +
                (suspectedPVCCount == 0 ? "本次不得将其他形态提示归到此类别。提前宽 QRS 的起源可在鉴别中讨论。" : "达到组合规则仅为待复核提示。"),
            "各间期：依次为中位数、最低、最高（ms）、有效搏数。"
        ]
        if let note = tracing.clippingNote { lines.insert(note, at: 1) }
        for metric in Metric.allCases {
            if let s = analysis.summaries[metric] {
                lines.append("\(metric.title) \(Self.n(s.median)), \(Self.n(s.minimum)), \(Self.n(s.maximum)), n=\(s.count)")
            } else { lines.append(metric.title + " 无可测值") }
        }
        lines.append("成人静息参考：心率 60–100 bpm，PR 120–200 ms，QRS 通常 70–100 ms，≥120 ms 增宽；QT 随心率变化。Framingham QTc 延长参考界值男 ≥450、女 ≥460 ms，其他校正公式需单独解释。")
        let variability = analysis.heartRateVariability
        switch variability.context {
        case .likelySinus: lines.append("HRV 背景：本机提示窦性可能。")
        case .uncertain: lines.append("HRV 背景：窦性来源未充分确认，筛选后的 RR 仍不可直接认定为 NN。")
        case .irregular, .reportedAF, .insufficient: lines.append("HRV 背景：节律或质量不满足常规窦性 HRV 解读条件。")
        }
        for mode in HRVMode.allCases {
            let s = variability.statistics(for: mode)
            lines.append("HRV \(mode.rawValue)：\(s.count) 个间期，\(s.pairs.count) 个连续对，总时长 \(Self.n(s.totalSeconds)) s，最长连续段 \(Self.n(s.longestRunSeconds)) s。meanRR \(Self.n(s.mean)), median \(Self.n(s.median)), min–max \(Self.n(s.minimum))–\(Self.n(s.maximum)), Q1/Q3 \(Self.n(s.q1))/\(Self.n(s.q3)), SDRR \(Self.n(s.sd)), RMSSD \(Self.n(s.rmssd)), SDSD \(Self.n(s.sdsd)), SD1/SD2 \(Self.n(s.sd1))/\(Self.n(s.sd2))（均 ms）；CV \(Self.n(s.coefficientOfVariation))%，差值 >50 ms 为 \(s.count50.map(String.init) ?? "缺失") 对，占 \(Self.n(s.p50))%。")
        }
        let beats = session.beats.sorted { $0.anchor < $1.anchor }
        beatCount = beats.count
        duration = tracing.duration
        let results = Dictionary(uniqueKeysWithValues: analysis.results.map { ($0.id, $0) })
        let intervals = Dictionary(uniqueKeysWithValues: variability.intervals.map { ($0.endBeat.id, $0) })
        let findings = Dictionary(grouping: analysis.observations, by: { $0.beat.id })
        lines.append("逐搏表：#序号 @记录起始后秒。数值顺序 RR/PR/QRS/QT/QTc（ms）；端点顺序 P起/P峰/QRS起/R/QRS终/T峰/T终（相对本搏 R 的 ms）。— 表示无可测值。")
        for (offset, beat) in beats.enumerated() {
            let prefix = "#\(offset + 1) @\(Self.n(beat.anchor, 3))s"
            guard let result = results[beat.id] else { lines.append(prefix + " 已人工排除"); continue }
            let metrics = Metric.allCases.map { Self.n(result.values[$0], 0) }.joined(separator: "/")
            let points = Landmark.allCases.map { point in
                Self.n(beat.effective(point).map { ($0 - beat.anchor) * 1000 }, 0)
            }.joined(separator: "/")
            var detail = [prefix, metrics, points]
            if beat.verifiedR { detail.append("R 已人工确认") }
            for marker in Landmark.allCases where beat.landmarks[marker] != nil {
                detail.append("人工" + marker.label + "，原自动时间 " + Self.n(beat.automatic?.points[marker], 3) + " s")
            }
            let changes = Metric.allCases.filter { result.originalValues[$0] != result.values[$0] && result.originalValues[$0] != nil }
            if !changes.isEmpty {
                detail.append("原自动 " + changes.map { $0.rawValue + "=" + Self.n(result.originalValues[$0], 1) }.joined(separator: " "))
            }
            for metric in Metric.allCases {
                if let reason = result.notes[metric] { detail.append(metric.rawValue + " " + reason) }
            }
            if let interval = intervals[beat.id], interval.exclusion != nil { detail.append("HRV 剔除 " + interval.statusText) }
            for obs in (findings[beat.id] ?? []).sorted(by: { $0.kind.rawValue < $1.kind.rawValue }) {
                detail.append(obs.kind.rawValue + " " + obs.detail)
            }
            lines.append(detail.joined(separator: " | "))
        }
        lines.append("当前个人资料（自填，可能晚于本次心电记录）：")
        if let updated = profile.updatedAt { lines.append("最近保存 " + ISO8601DateFormatter().string(from: updated)) }
        for field in ProfileNumber.allCases where profile.value(field) != nil {
            lines.append(field.label + " " + profile[field] + " " + profile.unit(field))
        }
        lines.append("生理性别 \(profile.sex.rawValue)；尼古丁 \(profile.nicotine.rawValue)；家中二手烟 \(profile.indoorSmoke.rawValue)；降脂治疗 \(profile.lipidTreatment.rawValue)；降压治疗 \(profile.bpTreatment.rawValue)；确诊糖尿病 \(profile.diabetes.rawValue)。")
        if let bmi = profile.bmi { lines.append("已由保存的身高体重算得 BMI " + Self.n(bmi, 2) + " kg/m²。") }
        lines.append("BMI 界值：" + profile.bmiReference.rawValue + "。血糖评分输入：" + (profile.diabetes == .yes ? "HbA1c" : profile.glucoseSource.rawValue))
        for item in DietItem.allCases {
            if let answer = profile.dietAnswers[item.rawValue] { lines.append("MEPA " + item.rawValue + (answer ? "：符合" : "：不符合")) }
        }
        lines.append("AHA 成人 Life’s Essential 8：\(health.completeCount)/8 项可评；总分 " + Self.n(health.total, 3) + " /100。" + (health.ageMessage ?? (health.total == nil ? health.pendingDescription : "八项等权。")))
        lines += health.components.map { $0.domain.rawValue + " " + $0.scoreLabel + " · " + $0.detail }
        // JSON-quoted free text keeps patient narrative distinct from clinician- or program-derived facts.
        for (label, text) in [("个人既往史", profile.history), ("用药", profile.medications), ("长期相关情况", profile.context), ("这次记录时的情况或问题", question)] {
            let quoted = (try? JSONEncoder().encode(text)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
            lines.append(label + "（用户自述）：" + (text.isEmpty ? "未填写" : quoted))
        }
        text = lines.joined(separator: "\n")
        fingerprint = ReviewArchive.key(for: Data(("review-ai-v2|" + recordKey + "|" + text).utf8))
    }

    private static func n(_ v: Double?, _ p: Int = 1) -> String {
        guard let v, v.isFinite else { return "—" }
        return String(format: "%.*f", locale: Locale(identifier: "en_US_POSIX"), p, v)
    }
}

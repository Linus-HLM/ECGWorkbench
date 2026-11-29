import ECGCore
import Foundation

struct VerificationFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    guard condition() else { throw VerificationFailure(message: message) }
}

func verifySample(_ tracing: Tracing, _ candidates: [Beat], data: Data) throws {
    try check(tracing.duration == 30 && tracing.calibration.sampleRate == 512, "样本时间轴或采样率不符。")
    try check(tracing.rows.map { $0.samples.count } == [4935, 5120, 5120], "样本各行点数不符。")
    try check(abs((tracing.rows[0].samples.first?.time ?? 0) - 185.0 / 512) < 0.0002,
              "起始校准段未被正确保留。")
    for (first, second) in zip(tracing.rows, tracing.rows.dropFirst()) {
        guard let last = first.samples.last, let next = second.samples.first else {
            throw VerificationFailure(message: "空波形行。")
        }
        try check(abs(next.time - last.time - 1.0 / 512) < 0.0002, "跨行时间不连续。")
    }

    var session = ReviewSession(beats: candidates)
    let unreviewed = ReviewAnalysis(tracing: tracing, session: session)
    try check(unreviewed.bpm != nil && Metric.allCases.allSatisfy { unreviewed.summaries[$0] != nil },
              "导入零操作时缺少自动测量。")
    try check(Landmark.allCases.allSatisfy { mark in candidates.contains { $0.effective(mark) != nil } },
              "自动端点覆盖不足。")
    try check(candidates.allSatisfy { !$0.verifiedR && $0.landmarks.isEmpty }, "自动端点被误记为人工标注。")
    let indices = session.beats.indices.filter { (12...17).contains(session.beats[$0].anchor) }
    try check(indices.count >= 4, "样本第二行的候选点不足。")
    for index in indices {
        let time = session.beats[index].anchor
        session.beats[index].verifiedR = true
        try check(session.beats[index].set(.pOnset, at: time - 0.16), "P 端点测试失败。")
        try check(session.beats[index].set(.qrsOnset, at: time - 0.035), "QRS 起点测试失败。")
        try check(session.beats[index].set(.qrsEnd, at: time + 0.04), "QRS 终点测试失败。")
        try check(session.beats[index].set(.tEnd, at: time + 0.32), "T 终点测试失败。")
    }
    let selectedIndex = indices[1]
    let id = session.beats[selectedIndex].id
    session.selectedBeat = id
    let baseline = ReviewAnalysis(tracing: tracing, session: session)
    guard let baselineResult = baseline.results.first(where: { $0.id == id }),
          let rr = baselineResult.values[.rr], let qt = baselineResult.values[.qt],
          let qtc = baselineResult.values[.qtc], let originalRR = baselineResult.automaticRR else {
        throw VerificationFailure(message: "核对后的间期缺失。")
    }
    try check(abs((baselineResult.values[.pr] ?? 0) - 125) < 1e-6, "PR 中位数计算不符。")
    try check(abs(qtc - (qt + 154 * (1 - rr / 1_000))) < 1e-6, "Framingham 校正不符。")
    try check(baseline.referenceShape != nil, "已核对心搏未生成 QRS 形态叠加。")

    let oldR = session.beats[selectedIndex].anchor
    try check(session.beats[selectedIndex].set(.rPeak, at: oldR + 0.01), "拖动后的 R 点未更新。")
    try check(!session.beats[selectedIndex].set(.qrsEnd, at: oldR - 0.10), "无序端点未被拦截。")
    session.formula = .fridericia
    let corrected = ReviewAnalysis(tracing: tracing, session: session)
    guard let correctedResult = corrected.results.first(where: { $0.id == id }),
          let newRR = correctedResult.values[.rr], let newQTc = correctedResult.values[.qtc] else {
        throw VerificationFailure(message: "手动校正或切换公式后结果缺失。")
    }
    try check(abs(newRR - rr - 10) < 1e-6, "R 点校正后 RR 未重算。")
    try check(abs(newQTc - qt / cbrt(newRR / 1_000)) < 1e-6, "Fridericia 校正不符。")
    try check(correctedResult.automaticRR == originalRR, "原自动值未保留。")
    session.beats[selectedIndex].missing[.qt] = .indistinct
    let marked = ReviewAnalysis(tracing: tracing, session: session).results.first { $0.id == id }
    try check(marked?.values[.qrs] != nil && marked?.values[.qt] == nil && marked?.values[.qtc] == nil,
              "逐指标无法测量状态未生效。")

    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let archive = ReviewArchive(directory: directory)
    let key = ReviewArchive.key(for: data)
    try archive.save(session, for: key)
    let reopened = try archive.load(for: ReviewArchive.key(for: data))
    try check(reopened?.selectedBeat == id && reopened?.formula == .fridericia
              && reopened?.beats[selectedIndex].landmarks[.rPeak] == oldR + 0.01
              && reopened?.beats[selectedIndex].missing[.qt] == .indistinct,
              "同一原 PDF 的复核记录恢复失败。")
    var legacy = session
    legacy.version = 1
    for i in legacy.beats.indices { legacy.beats[i].automatic = nil }
    let migrated = ReviewSession(automatic: candidates, restoring: legacy)
    let preserved = migrated.beats.first { $0.id == id }
    try check(migrated.beats.count == session.beats.count && preserved?.landmarks == session.beats[selectedIndex].landmarks
              && preserved?.automatic != nil && preserved?.missing[.qt] == .indistinct, "旧复核记录迁移失败。")
    try checkVariability()
    let variability = unreviewed.heartRateVariability
    for event in unreviewed.observations where event.kind == .earlyWide || event.kind == .pvc {
        let adjacent = variability.intervals.filter { $0.startBeat.id == event.beat.id || $0.endBeat.id == event.beat.id }
        try check(adjacent.filter { $0.included(in: .all) }.allSatisfy { !$0.included(in: .screened) },
                  "筛选后仍包含与提前心搏相连的间期。")
    }
    var verifiedSession = ReviewSession(beats: candidates)
    for i in verifiedSession.beats.indices { verifiedSession.beats[i].verifiedR = true }
    let verified = ReviewAnalysis(tracing: tracing, session: verifiedSession).heartRateVariability
    try check(verified.screened.count >= variability.screened.count && verified.all.count >= variability.all.count
              && verified.intervals.filter { $0.exclusion == .premature }.allSatisfy { !$0.included(in: .screened) },
              "人工确认应恢复可用 R 点，仍应剔除与提前心搏相连的间期。")
    for boundary in [10.0, 20.0] {
        try check(variability.intervals.contains { $0.startBeat.anchor < boundary && $0.endBeat.anchor > boundary && $0.milliseconds != nil },
                  "连续 PDF 换行错误打断 RR。")
    }
    try checkRhythmExamples()
    print("自动描记、节律正反例、端点修订、原值与归档迁移通过。")
}

do {
    let arguments = Array(CommandLine.arguments.dropFirst())
    if arguments.count == 2 && arguments[0] == "--check-local-ai" {
        try await verifyLocalAI(pdf: URL(fileURLWithPath: arguments[1]))
        exit(0)
    }
    if arguments == ["--check-ai-contract"] { try await verifyAIContract(); print("本机 AI 请求与故障路径验证通过。"); exit(0) }
    if arguments == ["--check-pdf-clipping"] { try verifyPDFClipping(); print("PDF 裁切与时间轴检查通过。"); exit(0) }
    if arguments == ["--check-health"] { try checkHealthProfile(); print("个人资料和 LE8 评分验证通过。"); exit(0) }
    if arguments == ["--evaluate-jsonl"] { try evaluateSignalStream(); exit(0) }
    if arguments == ["--check-hrv"] { try checkVariability(); print("HRV 验证通过。"); exit(0) }
    if arguments == ["--check-rhythms"] { try checkRhythmExamples(); print("节律用例通过。"); exit(0) }
    guard arguments.count == 1 || (arguments.count == 2 && arguments[0] == "--check-sample"),
          let path = arguments.last else {
        throw VerificationFailure(message: "用法：ecg-verify [--check-sample] 文件.pdf")
    }
    let data = try Data(contentsOf: URL(fileURLWithPath: path))
    let tracing = try WatchPDF.read(data)
    let candidates = BeatCandidates.propose(in: tracing)
    print("时长 \(Int(tracing.duration)) s，\(Int(tracing.calibration.sampleRate)) Hz")
    for row in tracing.rows {
        print("\(Int(row.start))–\(Int(row.end)) s：\(row.samples.count) 点")
    }
    if let note = tracing.clippingNote { print(note) }
    print("定位候选 \(candidates.count) 个。")
    let analysis = ReviewAnalysis(tracing: tracing, session: ReviewSession(beats: candidates))
    print("本机初读", analysis.interpretation.rhythm.rawValue, "疑似室早数", analysis.interpretation.pvcCount)
    print("Apple 原报告", tracing.watchReport?.classification ?? "未识别")
    for metric in Metric.allCases {
        if let summary = analysis.summaries[metric] {
            print(metric.title, "可测", summary.count, "搏，中位数", Int(summary.median.rounded()), "ms")
        }
    }
    for mode in HRVMode.allCases {
        let stats = analysis.heartRateVariability.statistics(for: mode)
        print("HRV", mode.rawValue, "\(stats.count) 个间期 / \(stats.pairs.count) 个相邻对",
              "RMSSD", stats.rmssd.map { String(format: "%.1f", $0) } ?? "—",
              "SD", stats.sd.map { String(format: "%.1f", $0) } ?? "—",
              "p50", stats.p50.map { String(format: "%.1f", $0) } ?? "—")
    }
    if arguments.count == 2 { try verifySample(tracing, candidates, data: data) }
} catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(1)
}

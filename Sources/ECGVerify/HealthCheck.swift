import ECGCore
import Foundation

func checkHealthProfile() throws {
    func sub(_ p: PersonalProfile, _ domain: HealthDomain) -> Int? {
        CardiovascularHealth(p).components.first { $0.domain == domain }?.points
    }
    var p = PersonalProfile()
    try check(CardiovascularHealth(p).total == nil, "空资料产生了总分。")
    p[.age] = "30"; p[.height] = "180"; p[.weight] = "72"
    p[.moderate] = "30"; p[.vigorous] = "60"; p[.sleep] = "7"; p[.mepa] = "15"
    p.nicotine = .never; p.indoorSmoke = .no
    p[.systolic] = "118"; p[.diastolic] = "78"; p.bpTreatment = .no
    p.lipidUnit = .mg; p[.nonHDL] = "129"; p.lipidTreatment = .no
    p.diabetes = .no; p[.a1c] = "5.6"
    try check(CardiovascularHealth(p).total == 100, "完整高分样例错误。")
    p[.age] = "19"; try check(CardiovascularHealth(p).total == nil && sub(p, .body) == nil, "年龄适用条件失效。")
    p[.age] = "20"; p[.sleep] = "9"
    try check(CardiovascularHealth(p).total == 98.75, "分项等权计算有误。")
    p[.mepa] = ""; try check(CardiovascularHealth(p).completeCount == 7 && CardiovascularHealth(p).total == nil, "缺项不应归一化或置零。")
    for d in DietItem.allCases { p.dietAnswers[d.rawValue] = false }
    try check(sub(p, .diet) == 0 && CardiovascularHealth(p).completeCount == 8, "明确为零与缺失混淆。")
    p.dietAnswers[DietItem.beans.rawValue] = nil
    try check(sub(p, .diet) == nil, "未完成问卷得到分数。")
    p[.height] = "200"; p[.weight] = "92"; p.bmiReference = .asianPacific
    try check(sub(p, .body) == 75, "亚洲血统 BMI 界值错误。")
    p[.weight] = "70"; try check(sub(p, .body) == nil, "体重偏低时不应自动给满分。")
    let body = CardiovascularHealth(p).components.first { $0.domain == .body }
    try check(body?.scoreLabel == "需个体评估" && body?.detail.contains("17.5") == true, "已算出的 BMI 被误报为空。")
    p[.mepa] = "15"
    let partial = CardiovascularHealth(p)
    try check(partial.total == nil && partial.pendingBMIRange == 86.25...98.75, "BMI 待评时的八项平均值边界错误。")
    for (points, expected) in [("0",86.25), ("50",92.5), ("100",98.75)] {
        p[.assessedBMI] = points
        try check(CardiovascularHealth(p).total == expected && CardiovascularHealth(p).pendingBMIRange == nil, "未采用明确录入的个体评估。")
    }
    p[.weight] = "71"
    try check(p.value(.assessedBMI) == nil && CardiovascularHealth(p).total == nil, "体格改变后沿用了旧评定。")
    p.nicotine = .inhaled; p.indoorSmoke = .yes; try check(sub(p, .nicotine) == 5, "暴露修正错误。")
    p[.nonHDL] = "130"; p.lipidTreatment = .yes; p.setUnit(.mmol, for: .nonHDL)
    try check(sub(p, .lipids) == 40, "血脂单位转换或治疗修正错误。")
    p.setUnit(.mg, for: .nonHDL); try check(abs((p.value(.nonHDL) ?? 0) - 130) < 0.000001, "单位往返错误。")
    p.lipidTreatment = .unknown; try check(sub(p, .lipids) == nil, "未填用药史被默认为未治疗。")
    p[.systolic] = "119"; p[.diastolic] = "90"; p.bpTreatment = .yes
    try check(sub(p, .pressure) == 5, "血压应取较高分级并作治疗修正。")
    p[.diastolic] = "100"; try check(sub(p, .pressure) == 0, "分数低于 0。")
    p[.a1c] = "6.5"; try check(sub(p, .glucose) == nil, "自动确诊了糖尿病。")
    p.diabetes = .yes
    for (a, score) in [("6.9",40), ("7",30), ("8",20), ("9",10), ("10",0)] {
        p[.a1c] = a; try check(sub(p, .glucose) == score, "HbA1c 分界错误。")
    }
    p.diabetes = .no; p.glucoseSource = .fasting; p.glucoseUnit = .mg; p[.fasting] = "100"
    p.setUnit(.mmol, for: .fasting); try check(sub(p, .glucose) == 60, "空腹血糖单位或分界错误。")
    p[.age] = "NaN"; try check(p.validationError != nil, "无效数值被接受。"); p[.age] = "27"
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = PersonalProfileStore(directory: dir)
    try store.save(p)
    let restored = try store.load()
    try check(p == restored, "本地个人资料未正确恢复。")
}

func verifyLocalAI(pdf: URL) async throws {
    let data = try Data(contentsOf: pdf)
    let tracing = try WatchPDF.read(data)
    let key = ReviewArchive.key(for: data)
    let session = ReviewSession(beats: BeatCandidates.propose(in: tracing))
    let analysis = ReviewAnalysis(tracing: tracing, session: session)
    let evidence = ReviewEvidence(tracing: tracing, session: session, analysis: analysis, profile: PersonalProfile(), recordKey: key, question: "")
    let client = OllamaReview()
    let model = try await client.checkModel()
    guard model.vision, let image = WaveformImage.png(tracing) else { throw VerificationFailure(message: "本地模型或校准图像不支持视觉测试。") }
    let updates = DraftUpdates()
    let result = try await client.interpret(evidence, image: image) { await updates.add($0) }
    let count = await updates.count
    try check(count > 1, "本机模型未产生连续的可读增量。")
    print("完成前收到 \(count) 次可读预览。")
    let snapshot = SavedAIReview(evidence: evidence, question: "", info: model, includedImage: true, result: result)
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = AIReviewStore(directory: dir)
    try store.save(snapshot, for: key)
    let restored = try store.load(for: key)
    try check(restored?.fingerprint == evidence.fingerprint && restored?.result.summary == result.summary, "AI 解读归档未恢复。")
    var changed = session
    changed.formula = session.formula == .bazett ? .framingham : .bazett
    let revised = ReviewEvidence(tracing: tracing, session: changed, analysis: ReviewAnalysis(tracing: tracing, session: changed), profile: PersonalProfile(), recordKey: key, question: "")
    try check(revised.fingerprint != evidence.fingerprint, "更改测量后旧解读仍有效。")
    print("\(OllamaReview.model) 真实本机图文推理通过：\(evidence.beatCount) 搏、\(image.count) 字节波形图、证据 \(result.evidence.count) 条、建议 \(result.suggestions.count) 条、局限 \(result.limitations.count) 条。")
}

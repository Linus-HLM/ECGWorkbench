import ECGCore
import Foundation

func checkVariability() throws {
    let tracing = Tracing(signal: Array(repeating: 0, count: 4_500), sampleRate: 500)
    let times = [0.5, 1.5, 2.55, 3.50, 4.50, 5.65]
    let beats = times.map { Beat(candidate: nil, manualTime: $0) }
    func assess(_ sequence: [Beat]) -> HeartRateVariability {
        HeartRateVariability(tracing: tracing, beats: sequence, observations: [], rhythm: .regular)
    }
    func near(_ value: Double?, _ target: Double) -> Bool { value.map { abs($0 - target) < 1e-7 } ?? false }

    let full = assess(beats).screened
    try check(full.count == 5 && full.pairs.count == 4 && near(full.mean, 1_030)
              && near(full.sd, sqrt(5_750)) && near(full.rmssd, sqrt(9_375)), "HRV 均值、SD 或 RMSSD 不符。")
    try check(near(full.median, 1_000) && near(full.q1, 1_000) && near(full.q3, 1_050), "HRV 分位数不符。")
    try check(full.count50 == 2 && near(full.p50, 50), "恰好 50 ms 的变化不应计入 NN50。")
    // Rotated projections for pairs (1000,1050), (1050,950), (950,1000), (1000,1150).
    try check(near(full.sd1, sqrt(15_937.5 / 3)) && near(full.sd2, sqrt(10_937.5 / 3)), "Poincaré 轴离散度不符。")

    var edited = beats
    edited[3].missing[.rr] = .artifact
    let broken = assess(edited)
    try check(broken.all.count == 4 && broken.screened.pairs.count == 2 && near(broken.screened.rmssd, sqrt(12_500))
              && near(broken.screened.totalSeconds, 4.2) && near(broken.screened.longestRunSeconds, 2.15),
              "缺失间期被跨段配对或时长不符。")
    edited = beats
    edited[2].discarded = true
    let omitted = assess(edited)
    try check(omitted.all.count == 3 && omitted.all.pairs.count == 1
              && omitted.intervals.filter { $0.exclusion == .discarded }.count == 2, "跨越已排除心搏。")
    edited = beats
    try check(edited[2].set(.rPeak, at: 2.56), "校正 R 点失败。")
    try check(!near(assess(edited).all.rmssd, full.rmssd!), "校正后 HRV 未重算。")
    let constant = assess([1, 2, 3, 4].map { Beat(candidate: nil, manualTime: Double($0)) }).screened
    try check(near(constant.sd, 0) && near(constant.rmssd, 0) && near(constant.sd1, 0) && constant.count50 == 0,
              "等间期输入的零值有误。")
    let one = assess(Array(beats.prefix(2))).screened
    try check(one.sd == nil && one.rmssd == nil && one.count50 == nil && near(one.mean, 1_000),
              "单个间期错误地产生差值统计。")
    let none = assess([]).screened
    try check(none.mean == nil && none.p50 == nil && none.sd2 == nil && none.pairs.isEmpty, "空序列统计有误。")
}

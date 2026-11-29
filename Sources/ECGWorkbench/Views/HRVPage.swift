import ECGCore
import SwiftUI

struct HRVPage: View {
    @ObservedObject var model: WorkbenchModel
    @ViewState private var mode = HRVMode.screened
    @ViewState private var selectedID: UUID?
    @ViewState private var onlyExcluded = false
    @ViewState private var showingMethods = false

    var body: some View {
        if let hrv = model.analysis?.heartRateVariability, let tracing = model.tracing {
            let stats = hrv.statistics(for: mode)
            let nn = mode == .screened && hrv.context == .likelySinus
            let term = nn ? "NN" : "RR"
            let selected = hrv.intervals.first { $0.id == selectedID }
                ?? hrv.intervals.first { $0.exclusion == .premature }
                ?? hrv.intervals.first { $0.milliseconds != nil } ?? hrv.intervals.first
            VStack(alignment: .leading, spacing: 15) {
                coverage(hrv, stats: stats, duration: tracing.duration)
                HStack(alignment: .top, spacing: 9) {
                    HRVTile("RMSSD", value: stats.rmssd, unit: "ms", detail: "连续间期差的均方根",
                            icon: "waveform.path", wash: Theme.sageWash)
                    HRVTile(nn ? "SDNN 估计" : "SDRR", value: stats.sd, unit: "ms", detail: "间期的样本标准差",
                            icon: "arrow.left.and.right", wash: Theme.slateWash)
                    HRVTile("p\(term)50", value: stats.p50, unit: "%", detail: "\(stats.count50.map(String.init) ?? "—") / \(stats.pairs.count) 对差值超过 50 ms",
                            icon: "percent", wash: Theme.sandWash)
                    HRVTile("平均 \(term)", value: stats.mean, unit: "ms", detail: "纳入的 \(stats.count) 个间期",
                            icon: "ruler", wash: Theme.clayWash)
                }
                HStack(alignment: .top, spacing: 13) {
                    HRVIntervalChart(intervals: hrv.intervals, duration: tracing.duration, mode: mode,
                                     selectedID: selected?.id, select: { selectedID = $0 })
                    HRVPoincareChart(stats: stats, selectedID: selected?.id, select: { selectedID = $0 })
                        .frame(minWidth: 225, idealWidth: 310, maxWidth: 375)
                }.frame(height: 264)
                if let selected { selectedInterval(selected, pairs: stats.pairs) }
                comparison(hrv)
                audit(hrv, pairs: stats.pairs)
            }
        }
    }

    private func coverage(_ hrv: HeartRateVariability, stats: HRVStatistics, duration: Double) -> some View {
        let reviewed = model.beats.filter { !$0.discarded && $0.verifiedR }.count
        return VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .center, spacing: 14) {
                Text("间期筛选").font(.system(size: 18, weight: .semibold))
                Button { showingMethods = true } label: {
                    Image(systemName: "info.circle").foregroundStyle(Theme.accentInk)
                }.buttonStyle(.plain).help("计算方法与离线参考").accessibilityLabel("计算方法与离线参考")
                .popover(isPresented: $showingMethods) { methods }
                if reviewed > 0 {
                    Text("已沿用 \(reviewed) 个经核对的 R 点").font(.system(size: 11)).foregroundStyle(Theme.accentInk)
                }
                Spacer()
                Picker("计算序列", selection: $mode) {
                    ForEach(HRVMode.allCases) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 190).accessibilityLabel("计算序列")
            }
            HStack(spacing: 15) {
                coverageValue("参与计算 / 全部间期", "\(stats.count) / \(hrv.intervals.count)", "个")
                coverageValue("连续相邻对", "\(stats.pairs.count)", "对")
                coverageValue("有效时长合计", formatted(stats.totalSeconds, decimals: 1), "s")
                coverageValue("最长连续片段", formatted(stats.longestRunSeconds, decimals: 1), "s")
            }
            Rectangle().fill(Theme.accentInk.opacity(0.15)).frame(height: 1)
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: "info.circle")
                Text(contextNote(hrv.context) + " 本次记录 " + formatted(duration) + " 秒，比较时请匹配时长和测量条件。")
                    .fixedSize(horizontal: false, vertical: true)
            }.font(.system(size: 12)).foregroundStyle(Theme.accentInk)
            if mode == .all {
                Text("当前纳入所有可测 RR，包括自动筛除的间期。").font(.system(size: 11)).foregroundStyle(Theme.accentInk)
            }
        }.padding(17).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.accentWash, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func coverageValue(_ title: String, _ value: String, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 11)).foregroundStyle(Theme.accentInk)
            HStack(alignment: .lastTextBaseline, spacing: 4) {
                Text(value).font(.system(size: 24, weight: .medium, design: .rounded)).monospacedDigit()
                Text(unit).font(.caption).foregroundStyle(Theme.accentInk)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore).accessibilityLabel(title).accessibilityValue(value + " " + unit)
    }

    private func contextNote(_ rhythm: HRVRhythmContext) -> String {
        switch rhythm {
        case .likelySinus: "本机初读支持窦性起源。筛选后的 RR 用作正常窦性间期（NN）的估计，仍需结合波形复核。"
        case .uncertain: "本机尚未确认窦性起源。数值描述本段 RR 波动，标准差记作 SDRR。确认间期均为窦性 NN 后才可称为 SDNN。"
        case .irregular: "本机初读提示节律不规则。以下为 RR 离散度，异位或其他节律也会影响数值。"
        case .reportedAF: "Apple 原报告提示房颤。此处仅描述心室 RR 间期的离散程度，不能据此推断窦性自主神经调节。"
        case .insufficient: "本段节律证据不足。可用数据仅描述 RR 波动，缺少连续间期的指标显示为 —。"
        }
    }

    private func selectedInterval(_ interval: HRVInterval, pairs: [HRVPair]) -> some View {
        let change = pairs.first { $0.id == interval.id }?.difference
        let result = interval.statusText
        return HStack(spacing: 11) {
            Image(systemName: "scope").font(.system(size: 16, weight: .medium)).foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 3) {
                Text("第 \(interval.firstNumber) → \(interval.firstNumber+1) 搏")
                    .font(.system(size: 13, weight: .semibold))
                Text("\(formatted(interval.startBeat.anchor, decimals: 3)) – \(formatted(interval.endBeat.anchor, decimals: 3)) s")
                    .font(.system(size: 10)).monospacedDigit().foregroundStyle(Theme.muted)
            }
            Text(interval.milliseconds.map { "RR " + formatted($0, decimals: 1) + " ms" } ?? "RR 不可测")
                .font(.system(size: 12, weight: .semibold)).monospacedDigit()
            if let change { Text("Δ \(signed(change)) ms").font(.caption).monospacedDigit().foregroundStyle(Theme.muted) }
            Text(result).font(.system(size: 11)).foregroundStyle(interval.exclusion == nil ? Theme.sage : Theme.clay)
            Spacer(minLength: 3)
            Button { model.inspect(interval.reviewBeat) } label: { Label("查看原波形", systemImage: "arrow.up.right") }
                .buttonStyle(PillButtonStyle())
        }.padding(.horizontal, 14).padding(.vertical, 10).card(13)
    }

    private func comparison(_ hrv: HeartRateVariability) -> some View {
        let clean = hrv.screened, all = hrv.all
        return VStack(alignment: .leading, spacing: 11) {
            PanelTitle("统计明细", detail: "同一记录中，两种间期序列的直接对照")
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 9) {
                GridRow {
                    Text("指标"); Text("筛选后"); Text("全部可测 RR"); Text("计算口径")
                }.font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
                Divider()
                detailRow("平均间期", clean.mean, all.mean, "ms", "纳入间期的算术平均值")
                detailRow("中位间期", clean.median, all.median, "ms", "间期的第 50 百分位")
                GridRow {
                    Text("最小值 – 最大值"); Text(span(clean.minimum, clean.maximum)); Text(span(all.minimum, all.maximum))
                    Text("间期范围，单位 ms").foregroundStyle(Theme.muted)
                }
                GridRow {
                    Text("Q1 – Q3"); Text(span(clean.q1, clean.q3)); Text(span(all.q1, all.q3))
                    Text("第 25 至 75 百分位，单位 ms").foregroundStyle(Theme.muted)
                }
                detailRow("四分位距 IQR", iqr(clean), iqr(all), "ms", "Q3 减 Q1")
                detailRow("间期标准差", clean.sd, all.sd, "ms", "样本标准差，分母为间期数减一")
                detailRow("变异系数 CV", clean.coefficientOfVariation, all.coefficientOfVariation, "%", "100 × 间期标准差 / 平均间期")
                detailRow("RMSSD", clean.rmssd, all.rmssd, "ms", "相邻间期差值平方的平均值，再开方")
                detailRow("SDSD", clean.sdsd, all.sdsd, "ms", "连续间期有符号差值的样本标准差")
                GridRow {
                    Text("差值 >50 ms"); Text(fraction(clean)); Text(fraction(all))
                    Text("符合对数 / 全部有效相邻对数").foregroundStyle(Theme.muted)
                }
                detailRow("差值 >50 ms 占比", clean.p50, all.p50, "%", "差值取绝对值，恰好 50 ms 不计入")
                detailRow("SD1", clean.sd1, all.sd1, "ms", "散点在等值线垂直方向的样本标准差")
                detailRow("SD2", clean.sd2, all.sd2, "ms", "散点沿等值线方向的样本标准差")
            }.font(.system(size: 12)).monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
        }.padding(17).frame(maxWidth: .infinity, alignment: .leading).card()
    }

    private func detailRow(_ title: String, _ screened: Double?, _ all: Double?, _ unit: String, _ description: String) -> some View {
        GridRow {
            Text(title)
            Text(screened.map { formatted($0, decimals: 1) + " " + unit } ?? "—")
            Text(all.map { formatted($0, decimals: 1) + " " + unit } ?? "—")
            Text(description).foregroundStyle(Theme.muted)
        }
    }

    private func span(_ a: Double?, _ b: Double?) -> String {
        guard let a, let b else { return "—" }
        return "\(formatted(a, decimals: 1)) – \(formatted(b, decimals: 1))"
    }
    private func iqr(_ stats: HRVStatistics) -> Double? {
        guard let a = stats.q1, let b = stats.q3 else { return nil }
        return b - a
    }
    private func fraction(_ stats: HRVStatistics) -> String {
        stats.count50.map { "\($0) / \(stats.pairs.count)" } ?? "—"
    }
    private func signed(_ n: Double) -> String { (n > 0 ? "+" : "") + formatted(n, decimals: 1) }

    private func audit(_ hrv: HeartRateVariability, pairs: [HRVPair]) -> some View {
        let rows = hrv.intervals.filter { !onlyExcluded || $0.exclusion != nil }
        let changes = Dictionary(uniqueKeysWithValues: pairs.map { ($0.id, $0.difference) })
        return VStack(alignment: .leading, spacing: 11) {
            HStack {
                PanelTitle("逐间期明细", detail: "差值对应当前计算序列。点击一行复核相关心搏。")
                Spacer()
                Toggle("只看筛除或不可测", isOn: $onlyExcluded).toggleStyle(.checkbox).font(.caption)
                    .accessibilityLabel("只看筛除或不可测的间期")
            }
            HStack(spacing: 8) {
                Text("心搏").frame(width: 68, alignment: .leading)
                Text("结束时间 (s)").frame(width: 85, alignment: .trailing)
                Text("RR (ms)").frame(width: 80, alignment: .trailing)
                Text("相邻差 (ms)").frame(width: 91, alignment: .trailing)
                Text("默认筛选").padding(.leading, 9); Spacer()
            }.font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.muted).padding(.horizontal, 9)
            if rows.isEmpty {
                Text(onlyExcluded ? "没有筛除或不可测的间期。" : "本段缺少相邻心搏。")
                    .font(.callout).foregroundStyle(Theme.muted).padding(8)
            }
            LazyVStack(spacing: 2) {
                ForEach(rows) { row in
                    Button { model.inspect(row.reviewBeat) } label: {
                        HStack(spacing: 8) {
                            Text("\(row.firstNumber) → \(row.firstNumber+1)").frame(width: 68, alignment: .leading)
                            Text(formatted(row.endBeat.anchor, decimals: 3)).frame(width: 85, alignment: .trailing)
                            Text(formatted(row.milliseconds, decimals: 1)).frame(width: 80, alignment: .trailing)
                            Text(changes[row.id].map(signed) ?? "—").frame(width: 91, alignment: .trailing)
                            Text(row.statusText).foregroundStyle(row.exclusion == nil ? Theme.muted : Theme.clay)
                                .padding(.leading, 9)
                            Spacer()
                            Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(Theme.muted)
                        }.font(.system(size: 12)).monospacedDigit().padding(9).contentShape(Rectangle())
                         .background(row.firstNumber.isMultiple(of: 2) ? Theme.surface : Theme.inset, in: RoundedRectangle(cornerRadius: 6))
                    }.buttonStyle(.plain)
                     .accessibilityLabel("第 \(row.firstNumber) 至 \(row.firstNumber+1) 搏，\(row.statusText)")
                     .accessibilityValue("结束于 \(formatted(row.endBeat.anchor, decimals: 3)) 秒，RR \(formatted(row.milliseconds, decimals: 1)) ms")
                     .accessibilityHint("打开对应波形")
                }
            }
        }.padding(17).frame(maxWidth: .infinity, alignment: .leading).card()
    }

    private var methods: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("计算方法与离线参考").font(.headline).foregroundStyle(Theme.ink)
            Text("筛选会剔除涉及提前心搏、明显不同 QRS 形态及信号质量受限的间期。人工核对的 R 点可恢复质量受限的定位。人工排除的心搏、不可测的 RR 和采样缺口保留为断点。两侧间期不会拼接或插值。")
            Text("单个间期只支持描述长度。间期标准差至少需要两个间期，RMSSD 和超过 50 ms 的比例至少需要一对连续间期，SDSD、SD1、SD2 至少需要两对。")
            Text("约 30 秒的记录只反映本段波动。5 分钟或全天参考值有不同的记录条件。超短记录的频率分辨率有限，因此本页仅报告时域和散点图指标。")
            Divider()
            Text("ESC/NASPE Task Force · Heart rate variability (1996) · doi.org/10.1161/01.CIR.93.5.1043")
            Text("Muñoz 等 · Validity of (Ultra-)Short Recordings for HRV Measurements (2015) · doi.org/10.1371/journal.pone.0138921")
            Text("Kubios HRV User’s Guide · Analysis methods · kubios.com/downloads/Kubios_HRV_Users_Guide_3_1_0.pdf")
        }.font(.system(size: 12)).foregroundStyle(Theme.muted).textSelection(.enabled)
         .padding(17).frame(width: 405, alignment: .leading)
    }
}

private struct HRVTile: View {
    let title: String
    let value: Double?
    let unit: String
    let detail: String
    let icon: String
    let wash: Color
    init(_ title: String, value: Double?, unit: String, detail: String, icon: String, wash: Color) {
        self.title = title; self.value = value; self.unit = unit; self.detail = detail
        self.icon = icon; self.wash = wash
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold)).frame(width: 23, height: 23)
                    .background(wash, in: RoundedRectangle(cornerRadius: 7))
                Text(title).font(.system(size: 13, weight: .semibold))
            }
            HStack(alignment: .lastTextBaseline, spacing: 4) {
                Text(formatted(value, decimals: 1)).font(.system(size: 28, weight: .medium, design: .rounded)).monospacedDigit()
                Text(unit).font(.caption).foregroundStyle(Theme.muted)
            }
            Text(detail).font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(2)
        }.padding(13).frame(maxWidth: .infinity, alignment: .leading).card(15)
        .accessibilityElement(children: .ignore).accessibilityLabel(title)
        .accessibilityValue(formatted(value, decimals: 1) + " " + unit + "，" + detail)
    }
}

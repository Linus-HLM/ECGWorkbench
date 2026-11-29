import ECGCore
import SwiftUI

struct ReferenceNote {
    let range: String
    let scope: String
    let source: String
    let citation: String

    static let heartRate = Self(range: "60–100 bpm", scope: "成人清醒、静息时的常用范围。运动、睡眠和药物均可改变心率。本机心率取 60,000 除以可测 RR 的算术平均值（ms）。",
                                source: "American Heart Association · All About Heart Rate",
                                citation: "heart.org/en/health-topics/high-blood-pressure/the-facts-about-high-blood-pressure/all-about-heart-rate-pulse")

    static func forMetric(_ metric: Metric, formula: QTFormula = .framingham) -> Self {
        let standard = "Clinical Methods · Electrocardiography"
        let standardURL = "ncbi.nlm.nih.gov/books/NBK354/"
        let qt = "AHA/ACCF/HRS 心电图标准化建议 · 第 IV 部分（2009）"
        let qtURL = "doi.org/10.1161/CIRCULATIONAHA.108.191096"
        return switch metric {
        case .rr:
            Self(range: "600–1,000 ms", scope: "由成人静息心率 60–100 bpm 换算，仅作节律背景。RR 取相邻两个可定位的主峰间隔。", source: heartRate.source, citation: heartRate.citation)
        case .pr:
            Self(range: "120–200 ms", scope: "成人常规心电图的教学参考，从 P 波起点量到 QRS 起点。P 波起点不清时，本搏跳过 PR。", source: standard, citation: standardURL)
        case .qrs:
            Self(range: "通常 70–100 ms", scope: "成人 QRS ≥120 ms 通常视为增宽。标准心电图可跨导联寻找最早起点和最晚终点，手表单导联的可见时限可能不同。",
                 source: "MSD Manual Professional · Electrocardiography", citation: "msdmanuals.com/professional/cardiovascular-disorders/cardiovascular-tests-and-procedures/electrocardiography")
        case .qt:
            Self(range: "随心率变化", scope: "从 QRS 起点到 T 波终点。结合当前心率及 QTc 阅读。T 波多相或与基线难以区分时会降低可测性。",
                 source: qt, citation: qtURL)
        case .qtc:
            Self(range: formula == .framingham ? "延长 男 ≥450 / 女 ≥460 ms" : "需结合校正公式",
                 scope: "成人延长参考界值为男性 ≥450 ms、女性 ≥460 ms。校正公式、年龄、宽 QRS 和 RR 波动会影响解释。这里不推断生理性别。当前采用 " + formula.rawValue + "，" + formula.expression + "，QT 用 ms，RR 用秒。", source: qt, citation: qtURL)
        }
    }
}

struct ReferenceButton: View {
    let note: ReferenceNote
    @ViewState private var showing = false
    var body: some View {
        Button { showing.toggle() } label: {
            Image(systemName: "info.circle").font(.system(size: 12)).foregroundStyle(Theme.muted)
        }
        .buttonStyle(.plain).accessibilityLabel("查看参考范围及来源").help("查看参考范围及来源")
        .popover(isPresented: $showing) {
            VStack(alignment: .leading, spacing: 10) {
                Text(note.range).font(.headline)
                Text(note.scope).font(.callout)
                Divider()
                Text(note.source).font(.caption.weight(.semibold))
                Text(note.citation).font(.caption).foregroundStyle(Theme.muted).textSelection(.enabled)
            }.padding(17).frame(width: 300, alignment: .leading)
        }
    }
}

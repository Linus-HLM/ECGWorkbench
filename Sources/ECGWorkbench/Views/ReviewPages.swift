import ECGCore
import SwiftUI

struct BeatDataPage: View {
    @ObservedObject var model: WorkbenchModel
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            VStack(alignment: .leading, spacing: 13) {
                HStack {
                    PanelTitle("间期汇总", detail: "各指标独立统计，单位 ms")
                    Spacer()
                    Text("QTc 校正").font(.caption).foregroundStyle(Theme.muted)
                    FormulaPicker(model: model)
                }
                Grid(alignment: .leading, horizontalSpacing: 22, verticalSpacing: 9) {
                    GridRow {
                        ForEach(["指标", "中位数", "最小值", "最大值", "有效搏数", "成人参考"], id: \.self) { heading in
                            Text(heading).font(.caption).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    Divider()
                    ForEach(Metric.allCases) { metric in
                        let info = model.analysis?.summaries[metric]
                        let note = ReferenceNote.forMetric(metric, formula: model.session?.formula ?? .framingham)
                        GridRow {
                            Text(metric.title).fontWeight(.semibold)
                            Text(formatted(info?.median)).fontWeight(.semibold)
                            Text(formatted(info?.minimum)); Text(formatted(info?.maximum))
                            Text("\(info?.count ?? 0) / \(model.analysis?.results.count ?? 0)")
                            HStack(spacing: 5) { Text(note.range).font(.system(size: 11)); ReferenceButton(note: note) }
                        }
                    }
                }.font(.system(size: 13)).monospacedDigit()
            }.padding(18).card()
            VStack(alignment: .leading, spacing: 13) {
                PanelTitle("逐搏测量", detail: "点击一行定位原波形。空缺原因可在本搏测量中查看。")
                HStack(spacing: 0) {
                    ForEach(["心搏", "位置 (s)", "RR", "PR", "QRS", "QT", "QTc", "波形提示"], id: \.self) { head in
                        Text(head).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }.padding(.horizontal, 9)
                let byID = Dictionary(uniqueKeysWithValues: (model.analysis?.results ?? []).map { ($0.id, $0) })
                let events = Dictionary(grouping: model.analysis?.observations ?? [], by: { $0.beat.id })
                LazyVStack(spacing: 3) {
                    ForEach(Array(model.beats.enumerated()), id: \.element.id) { index, beat in
                        let result = byID[beat.id]
                        let flag = events[beat.id]?.first
                        Button { model.inspect(beat) } label: {
                            HStack(spacing: 0) {
                                Text(String(format: "%02d", index + 1)).fontWeight(.semibold).frame(maxWidth: .infinity, alignment: .leading)
                                Text(formatted(beat.anchor, decimals: 3)).frame(maxWidth: .infinity, alignment: .leading)
                                ForEach(Metric.allCases) { metric in
                                    Text(formatted(result?.values[metric])).frame(maxWidth: .infinity, alignment: .leading)
                                }
                                Text(beat.discarded ? "已排除" : (flag?.kind.rawValue ?? "—")).font(.system(size: 10))
                                    .foregroundStyle(flag?.kind.tone ?? Theme.muted).frame(maxWidth: .infinity, alignment: .leading)
                            }.font(.system(size: 12)).monospacedDigit().padding(9)
                             .background(beat.id == model.selectedBeat?.id ? Theme.accentWash.opacity(0.75) : (index.isMultiple(of: 2) ? Theme.inset : Theme.surface),
                                         in: RoundedRectangle(cornerRadius: 7))
                             .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }.padding(18).card()
        }
    }
}

struct FindingsPage: View {
    @ObservedObject var model: WorkbenchModel
    @ViewState private var filter: Observation.Kind?
    var body: some View {
        let all = model.analysis?.observations ?? []
        let available = Set(all.map(\.kind)).sorted { $0.priority < $1.priority }
        let visible = filter.map { kind in all.filter { $0.kind == kind } } ?? all
        return VStack(alignment: .leading, spacing: 15) {
            HStack {
                PanelTitle("定位波形事件", detail: "\(Set(all.map { $0.beat.id }).count) 搏触发提示 · 点击证据卡可查看对应波形")
                Spacer()
                Menu {
                    Button("全部提示") { filter = nil }
                    ForEach(available, id: \.self) { kind in Button(kind.rawValue) { filter = kind } }
                } label: { Label(filter?.rawValue ?? "全部提示", systemImage: "line.3.horizontal.decrease") }
                .fixedSize()
            }
            if visible.isEmpty {
                Label("本段未触发已支持的波形提示。", systemImage: "waveform.path.ecg")
                    .padding(22).frame(maxWidth: .infinity, alignment: .leading).card()
            }
            ForEach(visible) { event in
                Button { model.inspect(event.beat) } label: {
                    HStack(spacing: 14) {
                        Image(systemName: event.kind == .quality ? "waveform.badge.exclamationmark" : "waveform.path.ecg")
                            .frame(width: 36, height: 36).foregroundStyle(event.kind.tone)
                            .background(event.kind.tone.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
                        VStack(alignment: .leading, spacing: 6) {
                            Text(event.kind.rawValue).font(.system(size: 14, weight: .semibold))
                            Text(event.detail).font(.system(size: 12)).foregroundStyle(Theme.muted)
                        }
                        Spacer(minLength: 5)
                        VStack(alignment: .trailing, spacing: 4) {
                            Text("第 \(model.beatNumber(event.beat)) 搏")
                            Text("\(formatted(event.beat.anchor, decimals: 3)) s").foregroundStyle(Theme.muted)
                        }.font(.caption).monospacedDigit()
                        Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
                    }.padding(15).frame(maxWidth: .infinity, alignment: .leading).card().contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }
}

struct EvidencePage: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            VStack(alignment: .leading, spacing: 13) {
                PanelTitle("初读的依据", detail: "用于单导联学习与复核。疑似节律事件仍需结合原波形和临床背景。")
                block("窦性心律可能", "在可用的 I 导联式记录中，寻找重复出现的直立 P 波、P–QRS 对应、相近的 PR 和较规则的基础 RR。P 波证据不足时仅描述节律规则性。")
                block("疑似室性期前收缩", "比较提前程度、QRS 时限、与主导形态的差异、前段 P 波及其后间歇。呈插入性时序时要求更强的形态证据。证据不足的提前心搏单独提示。")
                block("波形标记", "QRS 主波向下时标为 QRS 主峰，仍作为相邻 RR 的时间基准。P 峰或 T 峰旁的问号表示识别到局部波形，但对应起点或终点无法可靠定位。")
                block("Apple 原报告", "来自 PDF 的分类标题和平均心率单独展示。它们不参与本机节律判断。")
                Text("MSD Manual Professional · Ventricular Premature Beats　/　Clinical Methods · Electrocardiography　/　Apple Support · ECG App")
                    .font(.caption).foregroundStyle(Theme.muted)
            }.padding(18).frame(maxWidth: .infinity, alignment: .leading).card()
            VStack(alignment: .leading, spacing: 12) {
                PanelTitle("自动描记的实测表现", detail: "LUDB v1.0.1 · 留出 100 份记录，仅使用 I 导联 · R 点匹配窗口 ±100 ms")
                Text("在人工标注区域内，程序定位了 923 个参考主峰中的 921 个。以下误差只统计双方均可测的间期。")
                    .font(.system(size: 12))
                HStack(spacing: 12) {
                    accuracy("PR", "20 ms", "500 / 711")
                    accuracy("QRS", "14 ms", "912 / 923")
                    accuracy("QT", "20 ms", "703 / 827")
                }
                Text("窦性来源的标签覆盖 92 份记录，本机在其中 31 份给出窦性初读。其余 8 份其他节律中，0 份给出窦性初读。")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
                Text("室早按整份记录对照。留出组 3 份阳性中提示 2 份，97 份阴性中提示 0 份。连同开发组，全部 7 份阳性中提示 2 份。漏提示较多，不能据此排除室早。此对照使用标准心电图机采集的 I 导联，Apple Watch PDF 上的临床准确度尚未建立。")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
                Text("Kalyakulina 等 · Lobachevsky University Electrocardiography Database · doi.org/10.13026/eegm-h675")
                    .font(.caption).foregroundStyle(Theme.muted).textSelection(.enabled)
            }.padding(18).frame(maxWidth: .infinity, alignment: .leading).card()
            VStack(alignment: .leading, spacing: 13) {
                PanelTitle("成人参考范围", detail: "范围、适用条件和文献均可离线查阅。")
                reference("静息心率", .heartRate)
                ForEach(Metric.allCases) { metric in
                    Divider()
                    reference(metric.title, .forMetric(metric))
                }
            }.padding(18).frame(maxWidth: .infinity, alignment: .leading).card()
        }
    }
    private func block(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 13, weight: .semibold))
            Text(detail).font(.system(size: 12)).foregroundStyle(Theme.muted)
        }
    }
    private func accuracy(_ label: String, _ value: String, _ count: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption.weight(.semibold))
            Text(value).font(.system(size: 22, weight: .semibold, design: .rounded))
            Text("绝对误差中位数 · \(count) 搏").font(.system(size: 10)).foregroundStyle(Theme.muted)
        }.padding(11).frame(maxWidth: .infinity, alignment: .leading).background(Theme.accentWash.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
    }
    private func reference(_ title: String, _ note: ReferenceNote) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text(title).font(.system(size: 12, weight: .semibold)).frame(width: 72, alignment: .leading)
            Text(note.range).font(.system(size: 12, weight: .medium)).frame(width: 145, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                Text(note.scope).font(.system(size: 12))
                Text(note.source + " · " + note.citation).font(.system(size: 10)).foregroundStyle(Theme.muted).textSelection(.enabled)
            }
            Spacer()
        }
    }
}

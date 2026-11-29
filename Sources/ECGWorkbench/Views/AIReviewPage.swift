import ECGCore
import SwiftUI

struct AIReviewPage: View {
    @ObservedObject var model: WorkbenchModel
    let openPDF: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Label("本机推理", systemImage: "cpu").font(.callout.weight(.semibold)).foregroundStyle(Theme.slate)
                    Text(OllamaReview.model).font(.system(size: 23, weight: .semibold, design: .rounded))
                    Text(model.connection).font(.callout).foregroundStyle(Theme.muted).textSelection(.enabled)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Button(model.checkingConnection ? "正在检查…" : "检查连接") { model.checkConnection() }
                    .buttonStyle(PillButtonStyle()).disabled(model.checkingConnection || model.aiPhase.busy)
            }.padding(19).card(fill: Theme.slateWash)

            VStack(alignment: .leading, spacing: 12) {
                Text("本次解读依据").font(.system(size: 17, weight: .semibold))
                if let tracing = model.tracing, let analysis = model.analysis {
                    inputRow("waveform.path.ecg", "心电波形", "\(tracing.calibration.lead) · \(formatted(tracing.duration)) 秒 · \(model.beats.count) 搏")
                    inputRow("chart.xyaxis.line", "测量与复核", "Apple 原报告、本机节律、逐搏端点、人工修订和波形提示")
                    inputRow("point.3.connected.trianglepath.dotted", "心率变异性", "筛选后 \(analysis.heartRateVariability.screened.count) 个间期 · 全部可测 \(analysis.heartRateVariability.all.count) 个")
                } else {
                    HStack { Label("导入可读取的 Apple Watch ECG 后可生成解读。", systemImage: "doc.badge.plus").font(.callout)
                        Spacer(); Button("导入 PDF", action: openPDF).buttonStyle(PillButtonStyle()) }
                }
                HStack {
                    inputRow("person.crop.circle", "个人资料", model.profile.updatedAt == nil ? "尚未填写，模型会注明资料缺失" : "已保存 · 健康评分 \(CardiovascularHealth(model.profile).completeCount)/8 项可评")
                    Spacer()
                    Button("编辑资料") { model.page = .profile }.buttonStyle(.plain).font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
                }
                if model.hasProfileChanges {
                    Label("有尚未保存的个人资料。请前往个人资料页保存或撤销修改。", systemImage: "pencil.circle")
                        .font(.caption).foregroundStyle(Theme.ochre)
                }
                if model.profileReadFailed { Text(model.profileError ?? "").font(.caption).foregroundStyle(Theme.clay) }
                if model.tracing != nil {
                    Divider()
                    Text("记录当时的情况或想问的问题").font(.callout.weight(.medium))
                    TextField("可选，如测量时在静坐、刚运动或感到心悸", text: $model.recordingQuestion, axis: .vertical)
                        .lineLimit(1...5).textFieldStyle(.plain).accessibilityLabel("记录当时的情况或想问的问题")
                        .padding(10).card(8, fill: Theme.inset).disabled(model.aiPhase.busy)
                    if model.recordingQuestion.count > 800 { Text("请将这段描述控制在 800 字内。").font(.caption).foregroundStyle(Theme.clay) }
                    HStack(spacing: 12) {
                        if model.aiPhase.busy {
                            ProgressView().controlSize(.small)
                            Text(model.aiPhase == .checking ? "正在核对本地模型…" : "模型正在阅读这份记录…").font(.callout)
                            Spacer()
                            Button("取消生成") { model.cancelAI() }.buttonStyle(PillButtonStyle())
                        } else {
                            Button { model.generateAI() } label: {
                                Label(model.aiReview == nil ? "生成本机解读" : "重新生成解读", systemImage: "sparkles")
                            }.buttonStyle(PillButtonStyle(primary: true))
                             .disabled(model.isLoading || model.hasProfileChanges || model.recordingQuestion.count > 800)
                            Text("仅连接此 Mac 的 Ollama").font(.caption).foregroundStyle(Theme.muted)
                        }
                    }
                }
            }.padding(18).card()

            if model.aiPhase == .generating && !model.aiDraft.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Label("正在生成 · 待核对", systemImage: "text.cursor").font(.headline)
                    Text(verbatim: model.aiDraft).font(.callout).lineSpacing(3).textSelection(.enabled)
                }.padding(18).frame(maxWidth: .infinity, alignment: .leading).card(fill: Theme.sageWash)
            }
            if case .failed(let problem) = model.aiPhase {
                Label(problem, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(Theme.clay).textSelection(.enabled)
            } else if model.aiPhase == .cancelled {
                Text("已取消本次生成。").font(.callout).foregroundStyle(Theme.muted)
            }
            if let note = model.aiArchiveNote { Text(note).font(.callout).foregroundStyle(Theme.ochre) }
            if !model.aiPhase.busy, let review = model.aiReview {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label("AI 解读", systemImage: "sparkles").font(.system(size: 19, weight: .semibold))
                        Spacer(); Text(review.generatedAt.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(Theme.muted)
                    }
                    Text(verbatim: review.result.summary).font(.system(size: 15)).lineSpacing(3).textSelection(.enabled)
                    Label(review.includedImage ? "已读整段校准波形图及逐搏数据" : "已读结构化逐搏数据", systemImage: "checkmark.circle").font(.caption).foregroundStyle(Theme.slate)
                }.padding(18).frame(maxWidth: .infinity, alignment: .leading).card(fill: Theme.sageWash)
                sourceComparison
                resultList("波形与测量依据", "waveform.path.ecg", review.result.evidence)
                resultList("下一步建议", "list.bullet.clipboard", review.result.suggestions)
                resultList("解读局限", "magnifyingglass", review.result.limitations)
                Text("模型生成的学习与复核意见。涉及诊断或用药决定时，请结合医生评估。")
                    .font(.caption).foregroundStyle(Theme.muted)
            }
        }
        .onAppear { model.restoreAIIfMatching(); model.checkConnection() }
    }

    @ViewBuilder private var sourceComparison: some View {
        if let analysis = model.analysis {
            VStack(alignment: .leading, spacing: 9) {
                Label("核对原始依据", systemImage: "doc.text.magnifyingglass").font(.system(size: 16, weight: .semibold))
                inputRow("applewatch", "Apple 原报告", model.tracing?.watchReport?.classification ?? "未识别")
                inputRow("waveform.path.ecg", "本机节律", analysis.interpretation.rhythm.rawValue)
                inputRow("scope", "疑似室早", "\(analysis.interpretation.pvcCount) 搏达到本机筛查条件")
                let events = analysis.observations.filter { $0.kind == .earlyWide || $0.kind == .pvc }
                ForEach(events) { event in
                    Button { model.inspect(event.beat) } label: {
                        HStack {
                            Text(event.kind.rawValue)
                            Text("第 \(model.beatNumber(event.beat)) 搏 · \(formatted(event.beat.anchor, decimals: 3)) s").monospacedDigit()
                            Image(systemName: "arrow.up.right")
                        }
                    }.font(.caption.weight(.medium)).foregroundStyle(Theme.accent).buttonStyle(.plain)
                }
            }.padding(17).frame(maxWidth: .infinity, alignment: .leading).card()
        }
    }

    private func inputRow(_ icon: String, _ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: icon).frame(width: 19).foregroundStyle(Theme.accent)
            Text(title).font(.callout.weight(.medium)).frame(width: 85, alignment: .leading)
            Text(value).font(.callout).foregroundStyle(Theme.muted)
        }
    }

    private func resultList(_ title: String, _ icon: String, _ items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Label(title, systemImage: icon).font(.system(size: 16, weight: .semibold))
            ForEach(Array(items.enumerated()), id: \.offset) { i, line in
                if i != 0 { Divider() }
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Circle().fill(Theme.accent).frame(width: 4, height: 4)
                    Text(verbatim: line).font(.callout).lineSpacing(2).textSelection(.enabled)
                    if let number = firstBeat(in: line) {
                        Spacer(minLength: 4)
                        Button("查看第 \(number) 搏") { model.inspect(model.beats[number - 1]) }
                            .font(.caption.weight(.medium)).buttonStyle(.plain).foregroundStyle(Theme.accent)
                    }
                }
            }
        }.padding(17).frame(maxWidth: .infinity, alignment: .leading).card()
    }

    private func firstBeat(in line: String) -> Int? {
        guard let match = line.range(of: #"(?:第\s*[0-9]+\s*(?:个心搏|心搏|搏)|#[0-9]+)"#, options: .regularExpression),
              let n = Int(line[match].filter(\.isNumber)), n > 0, n <= model.beats.count else { return nil }
        return n
    }
}

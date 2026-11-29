import ECGCore
import SwiftUI

struct BeatInspector: View {
    @ObservedObject var model: WorkbenchModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PanelTitle("本搏测量", detail: model.selectedBeat.map { "第 \(model.beatNumber($0)) 搏 · \(formatted($0.anchor, decimals: 3)) s" })
            if let beat = model.selectedBeat {
                if beat.discarded {
                    Text("本搏已排除，汇总已更新。").font(.callout).foregroundStyle(Theme.ochre)
                    Button("恢复心搏") { model.toggleDiscarded() }.buttonStyle(PillButtonStyle())
                } else if let result = model.selectedResult {
                    let events = model.analysis?.observations.filter { $0.beat.id == beat.id } ?? []
                    ForEach(events) { event in
                        VStack(alignment: .leading, spacing: 4) {
                            ToneDot(color: event.kind.tone, title: event.kind.rawValue)
                            Text(event.detail).font(.system(size: 11)).foregroundStyle(Theme.muted)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(9)
                            .background(event.kind.tone.opacity(0.085), in: RoundedRectangle(cornerRadius: 9))
                    }
                    ForEach(Metric.allCases) { metric in
                        let evidence = ReferenceNote.forMetric(metric, formula: model.session?.formula ?? .framingham)
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 5) {
                                Text(metric.title).font(.system(size: 13, weight: .semibold))
                                ReferenceButton(note: evidence)
                                Spacer()
                                Text(result.values[metric].map { formatted($0) + " ms" } ?? "—")
                                    .monospacedDigit().font(.system(size: 14, weight: .semibold))
                                if model.editing { qualityMenu(metric, beat: beat) }
                            }
                            Text(evidence.range).font(.system(size: 10)).foregroundStyle(Theme.muted)
                            if let reason = result.notes[metric] { Text(reason).font(.system(size: 11)).foregroundStyle(Theme.ochre) }
                            if let original = result.originalValues[metric], abs((result.values[metric] ?? .infinity) - original) >= 0.1 {
                                Text("原自动值 \(formatted(original)) ms").font(.caption).foregroundStyle(Theme.accent)
                            }
                            if metric == .qtc {
                                if let qt = result.values[.qt], let rr = result.values[.rr] {
                                    Text("QT \(formatted(qt)) ms · 前 RR \(formatted(rr)) ms").font(.system(size: 10)).foregroundStyle(Theme.muted)
                                }
                                FormulaPicker(model: model)
                            }
                        }
                        if metric != .qtc { Divider() }
                    }
                    if let shape = model.analysis?.shapes.first(where: { $0.id == beat.id }),
                       let reference = model.analysis?.referenceShape {
                        Divider()
                        Text("QRS 形态对照").font(.system(size: 13, weight: .semibold))
                        ShapeOverlay(reference: reference, selected: shape.normalized).frame(height: 75)
                        HStack { ToneDot(color: Theme.slate, title: "本搏"); ToneDot(color: Theme.sage, title: "记录中位形态") }
                        Text("按 R 点对齐，幅度已归一化。").font(.system(size: 10)).foregroundStyle(Theme.muted)
                    }
                }
            } else { Text("本段缺少可分析的心搏。").font(.callout).foregroundStyle(Theme.muted) }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).card()
    }

    private func qualityMenu(_ metric: Metric, beat: Beat) -> some View {
        Menu {
            ForEach(MissingReason.allCases) { reason in
                Button(reason.title) { model.setMissing(reason, for: metric) }
            }
            if beat.missing[metric] != nil {
                Divider()
                Button("恢复测量") { model.setMissing(nil, for: metric) }
            }
        } label: { Image(systemName: "ellipsis.circle") }
         .menuStyle(.borderlessButton).fixedSize().help("标记此项无法测量").accessibilityLabel("设置\(metric.title)的可测性")
    }
}

struct FormulaPicker: View {
    @ObservedObject var model: WorkbenchModel
    var body: some View {
        Menu {
            ForEach(QTFormula.allCases) { f in
                Button { model.updateFormula(f) } label: {
                    if f == model.session?.formula { Label(f.rawValue, systemImage: "checkmark") } else { Text(f.rawValue) }
                }
            }
        } label: {
            Text(model.session?.formula.rawValue ?? "Framingham").font(.system(size: 11, weight: .semibold))
        }.menuStyle(.borderlessButton).fixedSize().accessibilityLabel("QTc 公式").help("切换 QTc 公式并重算")
    }
}

struct EditingPanel: View {
    @ObservedObject var model: WorkbenchModel
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            PanelTitle("端点校正", detail: "拖动已有标记，或选中一个端点后在放大波形上落点。")
            if let beat = model.selectedBeat, !beat.discarded {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: 6)], alignment: .leading, spacing: 6) {
                    ForEach(Landmark.allCases) { mark in
                        Button { model.choose(.landmark(mark)) } label: {
                            HStack(spacing: 5) {
                                Circle().fill(Theme.landmark(mark)).frame(width: 6, height: 6)
                                Text(mark.label).font(.system(size: 11, weight: .medium))
                                Spacer(minLength: 0)
                            }.padding(7).frame(maxWidth: .infinity, alignment: .leading)
                                .background(model.tool == .landmark(mark) ? Theme.accentWash : Theme.inset, in: RoundedRectangle(cornerRadius: 7))
                        }.buttonStyle(.plain)
                    }
                }
                ForEach(Landmark.allCases.filter { beat.landmarks[$0] != nil }) { mark in
                    HStack {
                        Text("\(mark.label)  \(formatted(beat.landmarks[mark], decimals: 3)) s")
                        if let original = beat.automatic?.points[mark] { Text("原 \(formatted(original, decimals: 3)) s").foregroundStyle(Theme.muted) }
                        Spacer()
                        if mark != .rPeak || beat.candidate != nil { Button("撤销此项校正") { model.clear(mark) }.buttonStyle(.borderless) }
                    }.font(.caption)
                }
            }
            HStack {
                Button(model.tool == .addBeat ? "取消补记" : "补记遗漏心搏") { model.choose(.addBeat) }.buttonStyle(PillButtonStyle())
                Spacer()
                if let beat = model.selectedBeat {
                    Button(beat.discarded ? "恢复心搏" : "排除此搏") { model.toggleDiscarded() }.buttonStyle(.borderless)
                }
            }
        }.padding(15).frame(maxWidth: .infinity, alignment: .leading).card()
    }
}
private struct ShapeOverlay: View {
    let reference: [Double]
    let selected: [Double]

    var body: some View {
        Canvas { context, size in
            let scale = max(0.2, (reference + selected).map(abs).max() ?? 0.2)
            var axis = Path()
            axis.move(to: CGPoint(x: 0, y: size.height / 2))
            axis.addLine(to: CGPoint(x: size.width, y: size.height / 2))
            axis.move(to: CGPoint(x: size.width / 2, y: 0))
            axis.addLine(to: CGPoint(x: size.width / 2, y: size.height))
            context.stroke(axis, with: .color(Theme.majorGrid), lineWidth: 1)
            for (values, shade) in [(reference, Theme.sage), (selected, Theme.slate)] {
                var line = Path()
                for (index, value) in values.enumerated() {
                    let point = CGPoint(x: size.width * Double(index) / Double(max(values.count - 1, 1)),
                                        y: size.height / 2 - value / scale * size.height * 0.43)
                    if index == 0 { line.move(to: point) } else { line.addLine(to: point) }
                }
                context.stroke(line, with: .color(shade), lineWidth: 1.4)
            }
        }
        .padding(7)
        .background(Theme.inset, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityLabel("R 点对齐的当前心搏和中位 QRS 形态")
    }
}

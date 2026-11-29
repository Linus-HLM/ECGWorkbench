import ECGCore
import SwiftUI

struct ReportView: View {
    @ObservedObject var model: WorkbenchModel
    let tracing: Tracing
    let width: CGFloat
    private var sideWidth: CGFloat { min(365, max(228, width * 0.325)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let note = tracing.clippingNote {
                Label(note, systemImage: "waveform.badge.magnifyingglass").font(.callout).foregroundStyle(Theme.ochre)
            }
            if let analysis = model.analysis {
                HStack(alignment: .top, spacing: 14) {
                    interpretation(analysis)
                    FindingSummary(model: model, analysis: analysis).frame(width: sideWidth)
                }
                HStack(alignment: .top, spacing: 14) {
                    HealthScoreCard(model: model)
                    AIOverviewCard(model: model).frame(width: sideWidth)
                }
                HStack(spacing: 12) {
                    Text("核心测量").font(.system(size: 19, weight: .semibold))
                    Text("间期取可测心搏的中位数 · 成人参考").font(.system(size: 11)).foregroundStyle(Theme.muted)
                    Spacer()
                    Button { model.page = .beats } label: { Text("逐搏数据  ↗") }
                        .font(.system(size: 12, weight: .semibold)).buttonStyle(.plain).foregroundStyle(Theme.accent)
                }.padding(.top, 2)
                HStack(spacing: 8) {
                    MetricTile(title: "平均心率", value: analysis.bpm, unit: "bpm", count: analysis.summaries[.rr]?.count ?? 0,
                               denominator: "个 RR", note: .heartRate, icon: "heart.fill", tint: Theme.clayWash,
                               flagged: analysis.bpm.map { $0 < 60 || $0 > 100 } ?? false)
                    ForEach(Metric.allCases) { metric in
                        let summary = analysis.summaries[metric]
                        MetricTile(title: metric.title, value: summary?.median, unit: "ms", count: summary?.count ?? 0,
                                   denominator: "搏", note: .forMetric(metric, formula: model.session?.formula ?? .framingham),
                                   icon: metric.symbol, tint: metric.wash,
                                   flagged: metric.reviewThreshold(summary?.median))
                    }
                }
                HStack(alignment: .top, spacing: 14) {
                    DetailPanel(model: model, tracing: tracing)
                    RRTrend(model: model).frame(width: sideWidth)
                }
                RhythmStrips(model: model, tracing: tracing)
            }
        }
    }

    private func interpretation(_ analysis: ReviewAnalysis) -> some View {
        let report = analysis.interpretation
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "waveform.path.ecg.rectangle").font(.system(size: 15, weight: .medium))
                Text("本机节律初读").font(.system(size: 13, weight: .semibold))
                Spacer()
                Text("\(report.usableBeats) 搏可定位").font(.system(size: 11, weight: .medium))
            }.foregroundStyle(Theme.accentInk)
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(report.rhythm.rawValue).font(.system(size: width < 900 ? 25 : 31, weight: .semibold))
                        .tracking(-0.9).lineLimit(2).minimumScaleFactor(0.82)
                    Text(report.evidence).font(.system(size: 12)).foregroundStyle(Theme.accentInk)
                        .fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if width >= 930, let row = tracing.rows.first(where: { $0.start <= model.detailAnchor && $0.end >= model.detailAnchor }) {
                    let start = min(max(row.start, model.detailAnchor - 1.2), row.end - 2.5)
                    let excerpt = row.samples.filter { $0.time >= start && $0.time < start + 2.5 }
                    SignalPortrait(samples: excerpt).frame(width: min(142, width * 0.12), height: 62)
                        .accessibilityLabel("所选位置附近的实际心电波形")
                }
            }.frame(maxHeight: .infinity, alignment: .center)
            Rectangle().fill(Theme.accentInk.opacity(0.16)).frame(height: 1)
            Button { model.showingPDF = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "applewatch")
                    Text("Apple 原报告").fontWeight(.semibold)
                    if let source = tracing.watchReport {
                        Text(source.classification)
                        if let bpm = source.averageRate { Text("·  \(bpm) bpm").monospacedDigit() }
                    } else { Text("查看 PDF 原文") }
                    Spacer()
                    Image(systemName: "arrow.up.right")
                }.font(.system(size: 12))
            }.foregroundStyle(Theme.accentInk).buttonStyle(.plain)
        }.padding(19).frame(maxWidth: .infinity, alignment: .leading).frame(height: 174)
        .background(LinearGradient(colors: [Theme.accentWash, Theme.accentWash.opacity(0.75)], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

private struct SignalPortrait: View {
    let samples: [Sample]
    var body: some View {
        Canvas { context, size in
            guard let first = samples.first, let last = samples.last, last.time > first.time,
                  let low = samples.map(\.millivolts).min(), let high = samples.map(\.millivolts).max(), high > low else { return }
            var line = Path()
            for (i, s) in samples.enumerated() {
                let pt = CGPoint(x: (s.time - first.time) / (last.time - first.time) * size.width,
                                 y: 4 + (high - s.millivolts) / (high - low) * (size.height - 8))
                if i == 0 { line.move(to: pt) } else { line.addLine(to: pt) }
            }
            context.stroke(line, with: .color(Theme.accent.opacity(0.9)), style: .init(lineWidth: 1.65, lineCap: .round, lineJoin: .round))
        }
    }
}

struct FindingSummary: View {
    @ObservedObject var model: WorkbenchModel
    let analysis: ReviewAnalysis
    var body: some View {
        let findings = analysis.observations.filter { $0.kind != .quality }
        let count = Set(findings.map { $0.beat.id }).count
        let grouped = Dictionary(grouping: findings, by: \.kind)
        let ordered = grouped.keys.sorted { a, b in
            if a.priority != b.priority { return a.priority < b.priority }
            let x = grouped[a]?.count ?? 0, y = grouped[b]?.count ?? 0
            return x == y ? a.rawValue < b.rawValue : x > y
        }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("波形提示").font(.system(size: 15, weight: .semibold))
                Spacer()
                Button { model.page = .findings } label: { Image(systemName: "arrow.up.right") }
                    .buttonStyle(.plain).accessibilityLabel("查看所有波形提示")
            }
            HStack(alignment: .lastTextBaseline, spacing: 6) {
                Text("\(count)").font(.system(size: 36, weight: .semibold, design: .rounded)).monospacedDigit()
                Text("搏有提示").font(.system(size: 12)).foregroundStyle(Theme.muted)
                Spacer()
            }
            if ordered.isEmpty {
                Text("本段未触发已支持的波形提示。").font(.caption).foregroundStyle(Theme.muted)
            } else {
                ForEach(Array(ordered.prefix(2)), id: \.self) { kind in
                    if let group = grouped[kind], let first = group.first {
                        Button { model.inspect(first.beat) } label: {
                            HStack {
                                ToneDot(color: kind.tone, title: kind.rawValue)
                                Spacer()
                                Text("\(group.count) 搏").monospacedDigit()
                                Image(systemName: "chevron.right").font(.system(size: 9))
                            }.font(.system(size: 11)).contentShape(Rectangle())
                        }.buttonStyle(.plain).help("定位到 \(kind.rawValue) 的第一搏")
                    }
                }
            }
            Spacer(minLength: 0)
        }.padding(18).frame(maxWidth: .infinity, alignment: .leading).frame(height: 174).card(20, fill: Theme.surface)
    }
}

extension Observation.Kind {
    var tone: Color {
        switch self {
        case .pvc, .earlyWide, .premature, .qrsWide, .prLong, .prShort, .qtcLong: Theme.clay
        case .quality: Theme.ochre
        case .shape, .rr: Theme.accent
        case .p: Theme.sage
        }
    }
}

extension Metric {
    var symbol: String {
        switch self {
        case .rr: "arrow.left.and.right"
        case .pr: "point.topleft.down.to.point.bottomright.curvepath"
        case .qrs: "waveform.path.ecg"
        case .qt: "ruler"
        case .qtc: "function"
        }
    }
    var wash: Color {
        switch self {
        case .rr, .qt: Theme.sandWash
        case .pr: Theme.sageWash
        case .qrs, .qtc: Theme.slateWash
        }
    }
    func reviewThreshold(_ value: Double?) -> Bool {
        guard let value else { return false }
        switch self {
        case .pr: return !(120...200).contains(value)
        case .qrs: return value >= 120
        // A QTc threshold also requires a narrow QRS and appropriate patient context.
        case .rr, .qt, .qtc: return false
        }
    }
}

private struct MetricTile: View {
    let title: String
    let value: Double?
    let unit: String
    let count: Int
    let denominator: String
    let note: ReferenceNote
    let icon: String
    let tint: Color
    let flagged: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold)).frame(width: 22, height: 22)
                    .background(tint, in: RoundedRectangle(cornerRadius: 7))
                Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                ReferenceButton(note: note)
            }
            HStack(alignment: .lastTextBaseline, spacing: 3) {
                Text(formatted(value)).font(.system(size: 30, weight: .medium, design: .rounded))
                    .monospacedDigit().foregroundStyle(flagged ? Theme.clay : Theme.ink)
                Text(unit).font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.muted)
            }.lineLimit(1).minimumScaleFactor(0.76)
            Text(note.range).font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.muted)
                .lineLimit(1).minimumScaleFactor(0.74)
            Text("可测 \(count) \(denominator)").font(.system(size: 10)).foregroundStyle(Theme.muted)
        }.padding(11).frame(maxWidth: .infinity, alignment: .leading).card(14)
    }
}

struct RRTrend: View {
    @ObservedObject var model: WorkbenchModel
    var body: some View {
        let results = model.analysis?.results ?? []
        let points = results.compactMap { r in r.values[.rr].map { (r.beat, $0) } }
        let summary = model.analysis?.summaries[.rr]
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                PanelTitle("RR 趋势", detail: "\(points.count) 个相邻间期 · 点击定位")
                Spacer(minLength: 3)
                Button { model.page = .variability } label: {
                    Label("HRV", systemImage: "arrow.up.right")
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.accent)
                }.buttonStyle(.plain).accessibilityLabel("查看心率变异性").help("心率变异性详情")
            }
            HStack(alignment: .lastTextBaseline, spacing: 5) {
                Text(formatted(summary?.median)).font(.system(size: 26, weight: .medium, design: .rounded)).monospacedDigit()
                Text("ms 中位数").font(.caption).foregroundStyle(Theme.muted)
            }
            if points.count >= 2, let summary, let duration = model.tracing?.duration, duration > 0 {
                GeometryReader { geo in
                    let w = max(1, geo.size.width - 5), h = max(1, geo.size.height - 16)
                    let pad = max(25, (summary.maximum - summary.minimum) * 0.15)
                    let low = summary.minimum - pad, high = summary.maximum + pad
                    let xy = points.map { CGPoint(x: 3 + w * $0.0.anchor / duration, y: h * (high - $0.1) / (high - low)) }
                    Canvas { ctx, _ in
                        for fraction in [0.18, 0.5, 0.82] {
                            var guide = Path(); guide.move(to: .init(x: 0, y: h * fraction)); guide.addLine(to: .init(x: w, y: h * fraction))
                            ctx.stroke(guide, with: .color(Theme.majorGrid), style: .init(lineWidth: 0.7, dash: [3, 3]))
                        }
                        var path = Path()
                        for (i, pt) in xy.enumerated() {
                            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                        }
                        var fill = path
                        fill.addLine(to: .init(x: xy.last!.x, y: h)); fill.addLine(to: .init(x: xy[0].x, y: h)); fill.closeSubpath()
                        ctx.fill(fill, with: .linearGradient(.init(colors: [Theme.accent.opacity(0.25), Theme.accent.opacity(0.025)]), startPoint: .zero, endPoint: .init(x: 0, y: h)))
                        ctx.stroke(path, with: .color(Theme.accent), style: .init(lineWidth: 1.65, lineCap: .round, lineJoin: .round))
                        for (i, pt) in xy.enumerated() {
                            let selected = points[i].0.id == model.selectedBeat?.id
                            let radius: CGFloat = selected ? 3.5 : 1.7
                            ctx.fill(Path(ellipseIn: CGRect(x: pt.x-radius, y: pt.y-radius, width: 2*radius, height: 2*radius)),
                                     with: .color(selected ? Theme.ink : Theme.accent))
                        }
                        for fraction in [0.0, 0.5, 1.0] {
                            let anchor: UnitPoint = fraction == 0 ? .leading : (fraction == 1 ? .trailing : .center)
                            ctx.draw(Text("\(formatted(duration * fraction)) s").font(.system(size: 9)).foregroundStyle(Theme.muted),
                                     at: .init(x: w * fraction, y: h + 9), anchor: anchor)
                        }
                    }.contentShape(Rectangle()).gesture(SpatialTapGesture().onEnded { tap in
                        let time = duration * (tap.location.x - 3) / w
                        if let beat = points.min(by: { abs($0.0.anchor-time) < abs($1.0.anchor-time) })?.0 { model.inspect(beat) }
                    })
                }.frame(height: 99).accessibilityLabel("全记录的逐搏 RR 趋势")
            } else {
                Text("可连接的 RR 数量不足。").font(.caption).foregroundStyle(Theme.muted).frame(height: 99)
            }
            Divider()
            HStack {
                Text("范围").foregroundStyle(Theme.muted); Spacer()
                Text("\(formatted(summary?.minimum)) – \(formatted(summary?.maximum)) ms").monospacedDigit()
            }.font(.system(size: 11, weight: .medium))
        }.padding(17).frame(maxWidth: .infinity, alignment: .leading).card()
    }
}

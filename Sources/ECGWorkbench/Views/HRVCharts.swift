import ECGCore
import SwiftUI

/// Shared millisecond ticks with a nonzero domain even for a constant interval series.
private struct MillisecondScale {
    let bottom: Double
    let top: Double
    let ticks: [Double]

    init(_ values: [Double]) {
        let low = values.min() ?? 0, high = values.max() ?? 0
        let pad = max(10, (high - low) * 0.09)
        let lower = max(0, low - pad), upper = high + pad
        let targetStep = max(1, (upper - lower) / 3)
        let order = pow(10, floor(log10(targetStep)))
        let factor = [1.0, 2.0, 5.0, 10.0].first { $0 * order >= targetStep } ?? 10
        let step = factor * order
        bottom = floor(lower / step) * step
        top = max(bottom + step, ceil(upper / step) * step)
        ticks = Array(stride(from: bottom, through: top + 0.01 * step, by: step))
    }

    func fraction(_ value: Double) -> Double { (value - bottom) / (top - bottom) }
}

private func axisText(_ string: String) -> Text {
    Text(string).font(.system(size: 10)).foregroundStyle(Theme.muted)
}

private func stroke(_ ctx: GraphicsContext, from: CGPoint, to: CGPoint, color: Color, dashed: Bool = false) {
    var path = Path()
    path.move(to: from)
    path.addLine(to: to)
    ctx.stroke(path, with: .color(color), style: .init(lineWidth: 0.85, dash: dashed ? [3, 4] : []))
}

private func selectedRing(_ ctx: GraphicsContext, at pt: CGPoint) {
    let ring = Path(ellipseIn: CGRect(x: pt.x - 6, y: pt.y - 6, width: 12, height: 12))
    ctx.stroke(ring, with: .color(Theme.ink), lineWidth: 1.35)
}

struct HRVIntervalChart: View {
    let intervals: [HRVInterval]
    let duration: Double
    let mode: HRVMode
    let selectedID: UUID?
    let select: (UUID) -> Void

    var body: some View {
        let values = intervals.compactMap(\.milliseconds)
        VStack(alignment: .leading, spacing: 10) {
            PanelTitle("间期时间序列", detail: "每个点位于该间期的结束时刻")
            if values.isEmpty {
                emptyPlot("缺少可测的相邻 R 点。")
            } else {
                GeometryReader { geo in
                    let rect = CGRect(x: 38, y: 16, width: max(1, geo.size.width - 53), height: max(1, geo.size.height - 42))
                    let scale = MillisecondScale(values)
                    let span = max(duration, 0.001)
                    Canvas { ctx, _ in
                        for t in scale.ticks {
                            let y = rect.maxY - scale.fraction(t) * rect.height
                            stroke(ctx, from: .init(x: rect.minX, y: y), to: .init(x: rect.maxX, y: y), color: Theme.majorGrid, dashed: true)
                            ctx.draw(axisText(formatted(t)), at: .init(x: rect.minX - 5, y: y), anchor: .trailing)
                        }
                        ctx.draw(axisText("ms"), at: .init(x: 2, y: 3), anchor: .leading)
                        for fraction in [0.0, 0.25, 0.5, 0.75, 1.0] {
                            let x = rect.minX + fraction * rect.width
                            ctx.draw(axisText(formatted(span * fraction, decimals: (span * fraction).rounded() == span * fraction ? 0 : 1) + " s"),
                                     at: .init(x: x, y: rect.maxY + 13))
                        }
                        var path = Path()
                        var continuous = false
                        for interval in intervals {
                            guard interval.included(in: mode), let ms = interval.milliseconds else { continuous = false; continue }
                            let pt = CGPoint(x: rect.minX + interval.endBeat.anchor / span * rect.width,
                                             y: rect.maxY - scale.fraction(ms) * rect.height)
                            if continuous { path.addLine(to: pt) } else { path.move(to: pt) }
                            continuous = true
                        }
                        ctx.stroke(path, with: .color(Theme.sage), style: .init(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                        for interval in intervals {
                            let x = rect.minX + interval.endBeat.anchor / span * rect.width
                            let y = interval.milliseconds.map { rect.maxY - scale.fraction($0) * rect.height } ?? rect.maxY
                            let pt = CGPoint(x: x, y: y)
                            if interval.milliseconds == nil {
                                stroke(ctx, from: .init(x: x-3, y: y-3), to: .init(x: x+3, y: y+3), color: Theme.ochre)
                                stroke(ctx, from: .init(x: x-3, y: y+3), to: .init(x: x+3, y: y-3), color: Theme.ochre)
                            } else if interval.exclusion != nil {
                                var diamond = Path()
                                diamond.move(to: .init(x: x, y: y - 4))
                                diamond.addLine(to: .init(x: x+4, y: y))
                                diamond.addLine(to: .init(x: x, y: y+4))
                                diamond.addLine(to: .init(x: x-4, y: y))
                                diamond.closeSubpath()
                                ctx.fill(diamond, with: .color(Theme.surface))
                                ctx.stroke(diamond, with: .color(Theme.clay), lineWidth: 1.5)
                            } else {
                                let dot = Path(ellipseIn: .init(x: x-2.8, y: y-2.8, width: 5.6, height: 5.6))
                                ctx.fill(dot, with: .color(Theme.sage))
                            }
                            if selectedID == interval.id { selectedRing(ctx, at: pt) }
                        }
                    }.contentShape(Rectangle()).gesture(SpatialTapGesture().onEnded { tap in
                        guard rect.insetBy(dx: -5, dy: -6).contains(tap.location) else { return }
                        let t = span * (tap.location.x - rect.minX) / rect.width
                        if let closest = intervals.min(by: { abs($0.endBeat.anchor - t) < abs($1.endBeat.anchor - t) }) { select(closest.id) }
                    }).accessibilityLabel("间期时间序列，\(values.count) 个可测间期，明细表可逐项查看")
                }
            }
            HStack(spacing: 12) {
                ToneDot(color: Theme.sage, title: "筛选保留")
                Label("筛除", systemImage: "diamond").foregroundStyle(Theme.clay)
                if intervals.contains(where: { $0.milliseconds == nil }) { Label("不可测", systemImage: "xmark").foregroundStyle(Theme.ochre) }
            }.font(.system(size: 11)).foregroundStyle(Theme.muted)
        }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).card()
    }
}

struct HRVPoincareChart: View {
    let stats: HRVStatistics
    let selectedID: UUID?
    let select: (UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PanelTitle("Poincaré 散点图", detail: "前后两个连续间期 · \(stats.pairs.count) 对")
            if stats.pairs.isEmpty {
                emptyPlot("缺少连续的两个可用间期。")
            } else {
                GeometryReader { geo in
                    let side = max(1, min(geo.size.width - 56, geo.size.height - 42))
                    let rect = CGRect(x: (geo.size.width - side) / 2 + 10, y: 13, width: side, height: side)
                    let scale = MillisecondScale(stats.pairs.flatMap { [$0.previous, $0.current] })
                    let dots = stats.pairs.map { pair in
                        CGPoint(x: rect.minX + side * scale.fraction(pair.previous),
                                y: rect.maxY - side * scale.fraction(pair.current))
                    }
                    Canvas { ctx, _ in
                        for t in scale.ticks {
                            let x = rect.minX + side * scale.fraction(t), y = rect.maxY - side * scale.fraction(t)
                            stroke(ctx, from: .init(x: x, y: rect.minY), to: .init(x: x, y: rect.maxY), color: Theme.grid)
                            stroke(ctx, from: .init(x: rect.minX, y: y), to: .init(x: rect.maxX, y: y), color: Theme.grid)
                            ctx.draw(axisText(formatted(t)), at: .init(x: x, y: rect.maxY+8))
                            ctx.draw(axisText(formatted(t)), at: .init(x: rect.minX-4, y: y), anchor: .trailing)
                        }
                        ctx.draw(axisText("后 RR (ms)"), at: .init(x: rect.minX, y: 4), anchor: .leading)
                        ctx.draw(axisText("前 RR (ms)"), at: .init(x: rect.midX, y: rect.maxY+22))
                        stroke(ctx, from: .init(x: rect.minX, y: rect.maxY), to: .init(x: rect.maxX, y: rect.minY), color: Theme.muted, dashed: true)
                        for pt in dots {
                            let dot = Path(ellipseIn: .init(x: pt.x-3.5, y: pt.y-3.5, width: 7, height: 7))
                            ctx.fill(dot, with: .color(Theme.slate.opacity(0.69)))
                        }
                        if let index = stats.pairs.firstIndex(where: { $0.id == selectedID }) { selectedRing(ctx, at: dots[index]) }
                    }.contentShape(Rectangle()).gesture(SpatialTapGesture().onEnded { tap in
                        guard rect.insetBy(dx: -6, dy: -6).contains(tap.location) else { return }
                        func distance(_ p: CGPoint) -> CGFloat { hypot(p.x - tap.location.x, p.y - tap.location.y) }
                        if let i = dots.indices.min(by: { distance(dots[$0]) < distance(dots[$1]) }), distance(dots[i]) <= 15 {
                            select(stats.pairs[i].id)
                        }
                    }).accessibilityLabel("连续间期散点图，横纵轴等比例，\(stats.pairs.count) 对")
                }
            }
            HStack(spacing: 16) {
                Text("SD1  \(formatted(stats.sd1, decimals: 1)) ms")
                Text("SD2  \(formatted(stats.sd2, decimals: 1)) ms")
            }.font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.muted).monospacedDigit()
        }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).card()
    }
}

private func emptyPlot(_ reason: String) -> some View {
    Text(reason).font(.callout).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.inset, in: RoundedRectangle(cornerRadius: 10))
}

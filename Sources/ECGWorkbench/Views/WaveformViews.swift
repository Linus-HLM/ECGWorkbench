import ECGCore
import SwiftUI

struct WaveformWorkspace: View {
    @ObservedObject var model: WorkbenchModel
    let tracing: Tracing
    var body: some View {
        VStack(spacing: 15) {
            HStack(alignment: .top, spacing: 14) {
                VStack(spacing: 14) {
                    DetailPanel(model: model, tracing: tracing, full: true)
                    if model.editing { EditingPanel(model: model) }
                    RhythmStrips(model: model, tracing: tracing)
                }
                BeatInspector(model: model).frame(minWidth: 225, idealWidth: 260, maxWidth: 284)
            }
        }
    }
}

struct DetailPanel: View {
    @ObservedObject var model: WorkbenchModel
    let tracing: Tracing
    var full = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                PanelTitle("自动波形标注", detail: model.selectedBeat.map {
                    "第 \(model.beatNumber($0)) 搏   ·   峰值位置 \(formatted($0.anchor, decimals: 3)) s"
                } ?? "本段缺少可描记的心搏")
                Spacer(minLength: 4)
                Button { model.step(-1) } label: { Image(systemName: "chevron.left") }
                    .accessibilityLabel("上一搏").help("上一搏")
                Button { model.step(1) } label: { Image(systemName: "chevron.right") }
                    .accessibilityLabel("下一搏").help("下一搏")
                if full {
                    Menu {
                        ForEach([0.75, 1.05, 1.8, 3.0], id: \.self) { width in
                            Button("\(formatted(width, decimals: 2)) 秒") { model.zoom = width }
                        }
                    } label: { Image(systemName: "magnifyingglass") }.menuStyle(.borderlessButton).fixedSize()
                    .accessibilityLabel("改变时间窗")
                } else {
                    Button { model.page = .waveform } label: { Image(systemName: "arrow.up.right") }
                        .accessibilityLabel("打开波形复核").help("打开波形复核")
                }
            }.buttonStyle(.borderless).padding(.horizontal, 17)
            if full, model.editing, model.tool != .browse {
                Text(model.tool.instruction).font(.caption.weight(.medium)).foregroundStyle(Theme.accent).padding(.horizontal, 17)
            }
            BeatDetailChart(model: model, tracing: tracing, editable: full && model.editing)
                .frame(height: full ? 210 : 167)
            HStack(spacing: 12) {
                ToneDot(color: Theme.sage, title: "P 波")
                ToneDot(color: Theme.slate, title: "QRS 波群")
                ToneDot(color: Theme.clay, title: "T 波")
                Spacer(minLength: 0)
                if full {
                    Button(model.editing ? "完成校正" : "校正端点") { model.setEditing(!model.editing) }
                        .buttonStyle(PillButtonStyle(primary: model.editing))
                }
            }.foregroundStyle(Theme.muted).padding(.horizontal, 17)
            if full, let note = model.note { Text(note).font(.caption).foregroundStyle(Theme.ochre).padding(.horizontal, 17) }
        }.padding(.vertical, 15).card()
    }
}

struct RhythmStrips: View {
    @ObservedObject var model: WorkbenchModel
    let tracing: Tracing
    var body: some View {
        let mv = tracing.rows.flatMap { $0.samples.map(\.millivolts) }
        let low = mv.min() ?? -0.5, high = mv.max() ?? 0.5
        let mid = (high + low) / 2, half = max(0.5, (high-low) * 0.58)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                PanelTitle("全程节律带", detail: "点击任一心搏查看放大波形")
                Spacer()
                ToneDot(color: Theme.clay, title: "波形提示")
                ToneDot(color: Theme.ochre, title: "质量受限")
            }.foregroundStyle(Theme.ink).padding(.horizontal, 17).padding(.bottom, 5)
            ForEach(tracing.rows) { row in
                OverviewStrip(row: row, model: model, amplitude: (mid-half)...(mid+half)).frame(height: 66)
            }
        }.padding(.vertical, 15).card()
    }
}

private struct OverviewStrip: View {
    let row: TraceRow
    @ObservedObject var model: WorkbenchModel
    let amplitude: ClosedRange<Double>

    var body: some View {
        GeometryReader { geo in
            let plot = PlotFrame(size: geo.size, top: 5, bottom: 17, times: row.start...row.end, amplitude: amplitude)
            let findings = Dictionary(grouping: model.analysis?.observations ?? [], by: { $0.beat.id })
            let beats = model.beats.filter { (row.start..<row.end).contains($0.anchor) }
            Canvas { ctx, _ in
                plot.grid(in: ctx, minorTime: 0.2, majorTime: 1, minorAmplitude: 0.5, labels: false)
                for beat in beats where !beat.discarded {
                    guard let k = findings[beat.id]?.first?.kind else { continue }
                    let x = plot.x(beat.anchor)
                    let color = k == .quality ? Theme.ochre : Theme.clay
                    let halfWidth = max(2, plot.x(beat.anchor + 0.10) - x)
                    ctx.fill(Path(CGRect(x: x - halfWidth, y: plot.rect.minY, width: 2 * halfWidth, height: plot.rect.height)),
                             with: .color(color.opacity(0.12)))
                    var flag = Path()
                    flag.move(to: CGPoint(x: x - 3, y: plot.rect.minY))
                    flag.addLine(to: CGPoint(x: x + 3, y: plot.rect.minY))
                    flag.addLine(to: CGPoint(x: x, y: plot.rect.minY + 5))
                    flag.closeSubpath()
                    ctx.fill(flag, with: .color(color))
                }
                if let beat = model.selectedBeat, beats.contains(where: { $0.id == beat.id }) {
                    let band = CGRect(x: plot.x(max(row.start, model.detailRange.lowerBound)), y: plot.rect.minY,
                        width: plot.x(min(row.end, model.detailRange.upperBound)) - plot.x(max(row.start, model.detailRange.lowerBound)), height: plot.rect.height)
                    if band.width > 0 {
                        ctx.stroke(Path(band), with: .color(Theme.accent.opacity(0.75)), lineWidth: 1)
                    }
                }
                plot.trace([row.samples], in: ctx, lineWidth: 1.15)
            }.contentShape(Rectangle()).gesture(SpatialTapGesture().onEnded { tap in
                let t = plot.time(tap.location.x)
                if let beat = beats.min(by: { abs($0.anchor - t) < abs($1.anchor - t) }) {
                    model.inspect(beat)
                } else { model.focus(t) }
            }).accessibilityLabel("全程波形 \(Int(row.start)) 至 \(Int(row.end)) 秒")
        }
    }
}

private struct BeatDetailChart: View {
    @ObservedObject var model: WorkbenchModel
    let tracing: Tracing
    let editable: Bool
    private struct Handle: Identifiable {
        var id: Landmark
        var sample: Sample
        var title: String
        var label: CGPoint
        var dot: CGPoint
    }

    var body: some View {
        GeometryReader { geometry in
            let domain = model.detailRange
            let strips = tracing.rows.filter { $0.start < domain.upperBound && $0.end > domain.lowerBound }
                .map { $0.samples.filter { domain.contains($0.time) } }
            let values = strips.flatMap { $0.map(\.millivolts) }
            let low = values.min() ?? -0.4, high = values.max() ?? 0.4
            let mid = (low + high) / 2, half = max((high - low) * 0.58, 0.23)
            let plot = PlotFrame(size: geometry.size, top: 38, bottom: 19, times: domain, amplitude: (mid - half)...(mid + half))
            let handles = layout(plot: plot)
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    plot.grid(in: context, minorTime: model.zoom > 2 ? 0.1 : 0.04,
                              majorTime: model.zoom > 2 ? 0.5 : 0.2, minorAmplitude: 0.1, labels: true)
                    if let beat = model.selectedBeat, !beat.discarded {
                        for (a, b, color) in [(Landmark.pOnset, Landmark.pPeak, Theme.sage),
                                              (.qrsOnset, .qrsEnd, Theme.slate), (.tPeak, .tEnd, Theme.clay)] {
                            if let a = beat.effective(a), let b = beat.effective(b), a < b {
                                let x1 = plot.x(max(a, domain.lowerBound)), x2 = plot.x(min(b, domain.upperBound))
                                if x2 > x1 { context.fill(Path(CGRect(x: x1, y: plot.rect.minY, width: x2-x1, height: plot.rect.height)), with: .color(color.opacity(0.08))) }
                            }
                        }
                        for (point, corrected) in beat.landmarks {
                            if let original = beat.automatic?.points[point], abs(original - corrected) > 0.001,
                               domain.contains(original) {
                                var line = Path()
                                line.move(to: .init(x: plot.x(original), y: plot.rect.minY))
                                line.addLine(to: .init(x: plot.x(original), y: plot.rect.maxY))
                                context.stroke(line, with: .color(Theme.landmark(point).opacity(0.45)), style: .init(lineWidth: 1, dash: [3, 3]))
                            }
                        }
                    }
                    plot.trace(strips, in: context, lineWidth: 1.8)
                    for h in handles {
                        let color = Theme.landmark(h.id)
                        var leader = Path()
                        leader.move(to: .init(x: h.label.x, y: h.label.y + 6))
                        leader.addLine(to: .init(x: h.dot.x, y: plot.rect.minY + 1))
                        leader.addLine(to: h.dot)
                        context.stroke(leader, with: .color(color.opacity(0.55)), style: .init(lineWidth: 0.85, dash: [3, 2]))
                        let dot = Path(ellipseIn: CGRect(x: h.dot.x - 3.4, y: h.dot.y - 3.4, width: 6.8, height: 6.8))
                        context.fill(dot, with: .color(color))
                        context.stroke(dot, with: .color(Theme.surface), lineWidth: 1.15)
                    }
                }.contentShape(Rectangle()).gesture(SpatialTapGesture().onEnded { tap in
                    if editable, plot.rect.contains(tap.location) { model.clickWaveform(at: plot.time(tap.location.x)) }
                })
                ForEach(handles) { h in
                    let manual = model.selectedBeat?.landmarks[h.id] != nil
                    Text(h.title).font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.landmark(h.id)).padding(.horizontal, 4).padding(.vertical, 1)
                        .background(Theme.landmark(h.id).opacity(manual ? 0.20 : 0.10), in: Capsule())
                        .fixedSize().position(h.label)
                        .help("\(h.id.label) · \(formatted(h.sample.time, decimals: 3)) s · \(manual ? "人工校正" : "自动描记")")
                        .accessibilityLabel("\(manual ? "校正" : "自动")\(h.title)")
                    if editable && model.tool == .browse {
                        dragTarget(h, center: h.label, plot: plot, size: 22)
                        dragTarget(h, center: h.dot, plot: plot, size: 15)
                    }
                }
            }.coordinateSpace(name: "detailPlot").clipped()
        }
    }

    private func layout(plot: PlotFrame) -> [Handle] {
        guard let beat = model.selectedBeat, !beat.discarded else { return [] }
        var last = [CGFloat(-100), CGFloat(-100)]
        return Landmark.allCases.compactMap { mark in
            guard let t = beat.effective(mark), plot.times.contains(t), let sample = tracing.sample(at: t) else { return nil }
            let dot = CGPoint(x: plot.x(t), y: plot.y(sample.millivolts))
            let longLabel = mark == .qrsOnset || mark == .qrsEnd || (mark == .rPeak && beat.automatic?.negativeComplex == true)
            let radius: CGFloat = longLabel ? 25 : 17
            let lane = (last[0] + radius + 3 <= dot.x) ? 0 : (last[1] < last[0] ? 1 : 0)
            let x = min(plot.rect.maxX - radius, max(plot.rect.minX + radius, dot.x, last[lane] + radius + 3))
            last[lane] = x + radius
            var title = mark.label
            if mark == .rPeak, beat.automatic?.negativeComplex == true, beat.landmarks[mark] == nil { title = "QRS 主峰" }
            if beat.landmarks[mark] == nil && ((mark == .pPeak && beat.effective(.pOnset) == nil)
                || (mark == .tPeak && beat.effective(.tEnd) == nil)) { title += "?" }
            return Handle(id: mark, sample: sample, title: title, label: .init(x: x, y: lane == 0 ? 9 : 26), dot: dot)
        }
    }

    private func dragTarget(_ handle: Handle, center: CGPoint, plot: PlotFrame, size: CGFloat) -> some View {
        Color.clear.frame(width: size, height: size).contentShape(Rectangle()).position(center)
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("detailPlot"))
                .onChanged { event in
                    // Labels can be offset to prevent overlaps. Translate from the true original mark.
                    let deltaX = event.location.x - event.startLocation.x
                    let original = (dragging?.0 == handle.id ? dragging?.1 : nil) ?? handle.sample.time
                    if dragging == nil { dragging = (handle.id, original) }
                    _ = model.place(handle.id, at: plot.time(plot.x(original) + deltaX))
                }.onEnded { _ in dragging = nil; model.commit() })
            .accessibilityHidden(true)
    }
    @ViewState private var dragging: (Landmark, Double)?
}

private struct PlotFrame {

    let rect: CGRect
    let times: ClosedRange<Double>
    let amplitude: ClosedRange<Double>

    init(size: CGSize, top: CGFloat, bottom: CGFloat,
         times: ClosedRange<Double>, amplitude: ClosedRange<Double>) {
        rect = CGRect(x: 41, y: top, width: max(1, size.width - 59), height: max(1, size.height - top - bottom))
        self.times = times
        self.amplitude = amplitude
    }

    func x(_ time: Double) -> CGFloat {
        rect.minX + (time - times.lowerBound) / (times.upperBound - times.lowerBound) * rect.width
    }

    func y(_ value: Double) -> CGFloat {
        rect.maxY - (value - amplitude.lowerBound) / (amplitude.upperBound - amplitude.lowerBound) * rect.height
    }

    func time(_ x: CGFloat) -> Double {
        times.lowerBound + min(1, max(0, (x - rect.minX) / rect.width)) * (times.upperBound - times.lowerBound)
    }

    func grid(in context: GraphicsContext, minorTime: Double, majorTime: Double,
              minorAmplitude: Double, labels: Bool) {
        context.fill(Path(rect), with: .color(Theme.inset))
        var fine = Path()
        var major = Path()
        let lower = Int(ceil(times.lowerBound / minorTime - 0.0001))
        let upper = Int(floor(times.upperBound / minorTime + 0.0001))
        let ratio = max(1, Int((majorTime / minorTime).rounded()))
        if lower <= upper {
            for index in lower...upper {
                let time = Double(index) * minorTime
                let a = CGPoint(x: x(time), y: rect.minY)
                let b = CGPoint(x: x(time), y: rect.maxY)
                if index.isMultiple(of: ratio) {
                    major.move(to: a)
                    major.addLine(to: b)
                    let string = labels ? formatted(time, decimals: 1) : formatted(time)
                    context.draw(Text(string + " s").font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(Theme.muted), at: CGPoint(x: x(time), y: rect.maxY + 10))
                } else {
                    fine.move(to: a)
                    fine.addLine(to: b)
                }
            }
        }

        let yLow = Int(ceil(amplitude.lowerBound / minorAmplitude))
        let yHigh = Int(floor(amplitude.upperBound / minorAmplitude))
        if yLow <= yHigh {
            for index in yLow...yHigh {
                let value = Double(index) * minorAmplitude
                let coordinate = y(value)
                fine.move(to: CGPoint(x: rect.minX, y: coordinate))
                fine.addLine(to: CGPoint(x: rect.maxX, y: coordinate))
                if labels && index.isMultiple(of: 2) {
                    context.draw(Text(formatted(value, decimals: 1)).font(.system(size: 8, design: .monospaced))
                        .foregroundStyle(Theme.muted), at: CGPoint(x: rect.minX - 5, y: coordinate), anchor: .trailing)
                }
            }
        }
        context.stroke(fine, with: .color(Theme.grid), lineWidth: 0.65)
        context.stroke(major, with: .color(Theme.majorGrid), lineWidth: 0.8)
        context.stroke(Path(rect), with: .color(Theme.line), lineWidth: 0.8)
        if labels {
            context.draw(Text("mV").font(.system(size: 8)).foregroundStyle(Theme.muted),
                         at: CGPoint(x: rect.minX - 6, y: rect.minY - 8), anchor: .trailing)
        }
    }

    func trace(_ strips: [[Sample]], in context: GraphicsContext, lineWidth: CGFloat) {
        var graphics = context
        graphics.clip(to: Path(rect))
        var trace = Path()
        for points in strips {
            guard let first = points.first else { continue }
            trace.move(to: CGPoint(x: x(first.time), y: y(first.millivolts)))
            for point in points.dropFirst() {
                trace.addLine(to: CGPoint(x: x(point.time), y: y(point.millivolts)))
            }
        }
        graphics.stroke(trace, with: .color(Theme.trace),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
    }
}

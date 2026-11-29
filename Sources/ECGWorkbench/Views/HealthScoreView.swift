import ECGCore
import SwiftUI

private func scoreText(_ value: Double?) -> String {
    value?.formatted(.number.precision(.fractionLength(0...3))) ?? "—"
}

struct HealthScoreCard: View {
    @ObservedObject var model: WorkbenchModel
    @ViewState private var showingDetails = false
    private var health: CardiovascularHealth { CardiovascularHealth(model.profile) }

    var body: some View {
        let h = health
        HStack(spacing: 18) {
            ZStack {
                Circle().stroke(Theme.line, lineWidth: 5)
                if let total = h.total {
                    Circle().trim(from: 0, to: total / 100).stroke(Theme.accent, style: .init(lineWidth: 5, lineCap: .round)).rotationEffect(.degrees(-90))
                }
                VStack(spacing: 0) {
                    Text(scoreText(h.total)).font(.system(size: 24, weight: .semibold, design: .rounded)).minimumScaleFactor(0.50)
                    Text("/ 100").font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.muted)
                }.padding(6)
            }.frame(width: 70, height: 70).accessibilityElement(children: .ignore)
                .accessibilityLabel("心血管健康评分 " + (h.total.map { scoreText($0) + " 分，满分 100" } ?? h.pendingDescription))
            VStack(alignment: .leading, spacing: 6) {
                Text("心血管健康评分").font(.system(size: 16, weight: .semibold))
                Text("AHA Life’s Essential 8  ·  " + (h.level ?? "\(h.completeCount)/8 项可评"))
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.accentInk)
                if let bounds = h.pendingBMIRange {
                    Text("总分可能范围  " + scoreText(bounds.lowerBound) + "–" + scoreText(bounds.upperBound))
                        .font(.callout.weight(.semibold)).monospacedDigit()
                }
                Text(h.total == nil ? h.pendingDescription : "根据当前个人资料评估长期心血管健康。")
                    .font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 10) {
                Button { showingDetails = true } label: { Text("评分明细") }.buttonStyle(PillButtonStyle())
                Button("填写资料") { model.page = .profile }.buttonStyle(.plain).foregroundStyle(Theme.accent).font(.caption.weight(.medium))
            }
        }.padding(16).frame(maxWidth: .infinity, minHeight: 106, alignment: .leading).card()
        .sheet(isPresented: $showingDetails) {
            VStack(alignment: .leading, spacing: 14) {
                HStack { Text("评分明细").font(.title2.weight(.semibold)); Spacer(); Button("完成") { showingDetails = false }.keyboardShortcut(.cancelAction) }
                Text("AHA Life’s Essential 8 · 20 岁及以上成人").font(.callout).foregroundStyle(Theme.muted)
                HStack {
                    Text(scoreText(h.total) + " / 100").font(.title.weight(.semibold)).monospacedDigit()
                    Spacer()
                    Text(h.level ?? "\(h.completeCount)/8 项可评").foregroundStyle(Theme.muted)
                }
                if let bounds = h.pendingBMIRange {
                    Text("其余七项共 " + scoreText(bounds.lowerBound * 8) + " 分。八项总分等于（七项合计 + BMI 分项）÷ 8，目前可能为 " + scoreText(bounds.lowerBound) + " 至 " + scoreText(bounds.upperBound) + " 分。")
                        .font(.callout)
                }
                if let reason = h.ageMessage { Text(reason).font(.callout).foregroundStyle(Theme.ochre) }
                ForEach(h.components) { part in
                    HStack(spacing: 12) {
                        Image(systemName: part.domain.icon).foregroundStyle(Theme.accent).frame(width: 24)
                        Text(part.domain.rawValue).font(.callout.weight(.medium)).frame(width: 78, alignment: .leading)
                        Text(part.detail).font(.caption).foregroundStyle(Theme.muted)
                        Spacer()
                        Text(part.scoreLabel).font(.callout.weight(.medium)).monospacedDigit()
                    }
                    Divider()
                }
                Text("八项各为 0–100 分，总分为算术平均值。低水平 <50，中等 50 至不足 80，高水平 ≥80。此量表衡量长期健康因素；本次节律、异常波形及 HRV 请见心电报告。")
                    .font(.callout)
                Text(CardiovascularHealth.source).font(.caption).foregroundStyle(Theme.muted).textSelection(.enabled)
                Button("编辑个人资料") { showingDetails = false; model.page = .profile }.buttonStyle(PillButtonStyle(primary: true))
            }.padding(24).frame(width: 600).foregroundStyle(Theme.ink).background(Theme.surface)
        }
    }
}

struct AIOverviewCard: View {
    @ObservedObject var model: WorkbenchModel
    var body: some View {
        Button { model.page = .ai } label: {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Image(systemName: "sparkles").font(.system(size: 17, weight: .medium))
                    Text("本机 AI 解读").font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Image(systemName: "arrow.up.right").font(.caption.weight(.semibold))
                }
                Text(model.aiReview == nil ? "结合个人资料、逐搏测量和整段波形" : "查看这份记录的解读和建议")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                Text(OllamaReview.model).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.slate)
            }.padding(16).frame(maxWidth: .infinity, minHeight: 106, alignment: .leading).card(fill: Theme.slateWash)
        }.buttonStyle(.plain).accessibilityLabel("打开本机 AI 解读")
    }
}

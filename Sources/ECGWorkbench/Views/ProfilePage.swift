import ECGCore
import SwiftUI

struct ProfilePage: View {
    @ObservedObject var model: WorkbenchModel
    @ViewState private var section = Section.basic
    @ViewState private var showingDiet = false
    private enum Section: String, CaseIterable { case basic = "基本资料", habits = "生活方式", tests = "检查与治疗" }
    private var draft: PersonalProfile { model.profileDraft }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(systemName: "person.text.rectangle").font(.system(size: 25, weight: .light)).foregroundStyle(Theme.accentInk)
                VStack(alignment: .leading, spacing: 5) {
                    Text("我的健康资料").font(.system(size: 17, weight: .semibold))
                    Text("用于成人心血管健康评分和本机 AI 解读。各项均可留空。").font(.callout).foregroundStyle(Theme.muted)
                }
                Spacer()
                Button("保存资料") { model.saveProfile() }.buttonStyle(PillButtonStyle(primary: true)).keyboardShortcut("s")
                    .disabled(!model.hasProfileChanges || draft.validationError != nil || model.profileReadFailed)
            }.padding(18).card(fill: Theme.sageWash)
            HStack(spacing: 10) {
                Picker("资料类别", selection: $section) { ForEach(Section.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    .labelsHidden().pickerStyle(.segmented).frame(maxWidth: 340)
                Spacer()
                if let error = draft.validationError ?? model.profileError {
                    Text(error).font(.caption).foregroundStyle(Theme.clay)
                } else if model.hasProfileChanges {
                    Text("有未保存的修改").font(.caption).foregroundStyle(Theme.ochre)
                    Button("撤销修改") { model.profileDraft = model.profile }.font(.caption).buttonStyle(.plain).foregroundStyle(Theme.accent)
                } else if let date = draft.updatedAt {
                    Label("已保存 · " + date.formatted(date: .abbreviated, time: .shortened), systemImage: "checkmark.circle").font(.caption).foregroundStyle(Theme.accent)
                } else { Label("仅存此 Mac", systemImage: "lock").font(.caption).foregroundStyle(Theme.muted) }
            }
            switch section {
            case .basic: basic
            case .habits: habits
            case .tests: tests
            }
        }
    }

    private var basic: some View {
        VStack(alignment: .leading, spacing: 14) {
            group("个人与体格", "person.crop.circle", Theme.sageWash) {
                HStack(alignment: .top, spacing: 18) { number(.age); pick("生理性别", $model.profileDraft.sex) }
                HStack(alignment: .top, spacing: 18) { number(.height); number(.weight) }
                HStack(alignment: .bottom) {
                    pick("BMI 评分采用的成人界值", $model.profileDraft.bmiReference)
                    Spacer()
                    if let bmi = draft.bmi { Text("BMI  " + formatted(bmi, decimals: 1) + " kg/m²").font(.callout.weight(.medium)).foregroundStyle(Theme.accent) }
                }
            }
            if (draft.value(.age) ?? 0) >= 20, let bmi = draft.bmi, bmi < 18.5 {
                group("低体重的 BMI 分项", "scalemass", Theme.sageWash) {
                    number(.assessedBMI)
                    hint("仅在医生已结合病史给出 LE8 分项分数时录入。没有评定分值可留空。保存后更新总览。")
                }
            }
            group("病史与用药", "cross.case", Theme.slateWash) {
                narrative("已知病史及家族史", "例如既往确诊的疾病及时间", $model.profileDraft.history)
                narrative("当前药物", "可填写药名、剂量及服药时间", $model.profileDraft.medications)
                narrative("其他相关情况", "例如运动习惯或反复出现的症状", $model.profileDraft.context)
            }
        }
    }

    private var habits: some View {
        VStack(alignment: .leading, spacing: 14) {
            group("活动与睡眠", "figure.walk", Theme.sageWash) {
                HStack(spacing: 18) { number(.moderate); number(.vigorous); number(.sleep) }
                hint("按平常一周填写，若没有某强度活动请填 0。每分钟高强度活动折算为 2 分钟中等强度。")
            }
            group("尼古丁暴露", "lungs", Theme.slateWash) {
                HStack(alignment: .top, spacing: 18) {
                    pick("目前或既往使用情况", $model.profileDraft.nicotine)
                    pick("与会在家中室内吸烟的人同住", $model.profileDraft.indoorSmoke)
                }
            }
            group("饮食模式 · MEPA", "leaf", Theme.sandWash) {
                HStack(alignment: .bottom) {
                    number(.mepa)
                    Spacer()
                    Button(showingDiet ? "收起饮食问卷" : "填写 16 项饮食问卷") { showingDiet.toggle() }.buttonStyle(PillButtonStyle())
                }
                if !draft[.mepa].isEmpty { hint("当前使用录入的问卷总分。清空总分栏即可改用下方逐项答案。") }
                else { hint("也可直接完成这里的问卷。已答 \(draft.dietAnswers.count)/16 项。") }
                if showingDiet {
                    ForEach(DietItem.allCases, id: \.self) { item in
                        HStack {
                            Text(item.rawValue).font(.callout)
                            Spacer()
                            Picker(item.rawValue, selection: Binding<Answer>(get: {
                                draft.dietAnswers[item.rawValue].map { $0 ? .yes : .no } ?? .unknown
                            }, set: { answer in
                                model.profileDraft.dietAnswers[item.rawValue] = answer == .unknown ? nil : answer == .yes
                            })) {
                                Text("未答").tag(Answer.unknown); Text("符合").tag(Answer.yes); Text("不符合").tag(Answer.no)
                            }.labelsHidden().pickerStyle(.segmented).frame(width: 160)
                        }.disabled(!draft[.mepa].isEmpty)
                    }
                    hint("按通常饮食作答。饮酒项仅记录现状，无需为增加问卷得分而饮酒。MEPA 原量表 DOI 10.1111/jhn.12451。")
                }
            }
        }
    }

    private var tests: some View {
        VStack(alignment: .leading, spacing: 14) {
            group("静息血压", "heart", Theme.clayWash) {
                HStack(spacing: 18) { number(.systolic); number(.diastolic); pick("测量时接受降压药治疗", $model.profileDraft.bpTreatment) }
                hint("请填写规范静息测量的平均值。两项取较高分级，结合测量时的治疗情况评分。")
            }
            group("血脂", "drop", Theme.sandWash) {
                HStack(spacing: 18) { number(.nonHDL); unitPicker(.nonHDL); pick("抽血时接受降脂药治疗", $model.profileDraft.lipidTreatment) }
                hint("非 HDL 胆固醇可由同次化验的总胆固醇减去 HDL 胆固醇得到。")
            }
            group("血糖", "testtube.2", Theme.slateWash) {
                HStack(spacing: 18) { pick("是否已确诊糖尿病", $model.profileDraft.diabetes)
                    if draft.diabetes != .yes { pick("用于评分的化验", $model.profileDraft.glucoseSource) } }
                if draft.diabetes == .yes || draft.glucoseSource == .a1c { number(.a1c) }
                else { HStack(spacing: 18) { number(.fasting); unitPicker(.fasting) } }
                hint("有糖尿病史时采用 HbA1c。请按化验单单位填写，切换单位会换算已有数值。")
            }
        }
    }

    private func group<Content: View>(_ title: String, _ icon: String, _ tint: Color, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 9) {
                Image(systemName: icon).font(.system(size: 14, weight: .medium)).frame(width: 29, height: 29)
                    .background(tint, in: RoundedRectangle(cornerRadius: 8))
                Text(title).font(.system(size: 16, weight: .semibold))
            }
            content()
        }.padding(17).frame(maxWidth: .infinity, alignment: .leading).card()
    }

    private func number(_ field: ProfileNumber) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(field.label).font(.callout.weight(.medium))
            HStack {
                TextField("未填写", text: Binding(get: { draft[field] }, set: { model.profileDraft[field] = $0 }))
                    .textFieldStyle(.plain).accessibilityLabel(field.label)
                Text(draft.unit(field)).font(.caption).foregroundStyle(Theme.muted)
            }.padding(.horizontal, 10).frame(height: 31).card(7, fill: Theme.inset)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func narrative(_ label: String, _ placeholder: String, _ value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.callout.weight(.medium))
            TextField(placeholder, text: value, axis: .vertical).lineLimit(1...5).textFieldStyle(.plain)
                .accessibilityLabel(label).padding(.horizontal, 10).padding(.vertical, 8).card(7, fill: Theme.inset)
        }
    }

    private func pick<T: CaseIterable & Hashable & RawRepresentable>(_ title: String, _ selection: Binding<T>) -> some View where T.RawValue == String {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.callout.weight(.medium))
            Picker(title, selection: selection) { ForEach(Array(T.allCases), id: \.self) { Text($0.rawValue).tag($0) } }
                .labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func unitPicker(_ field: ProfileNumber) -> some View {
        pick("化验单单位", Binding(get: { field == .nonHDL ? draft.lipidUnit : draft.glucoseUnit },
                               set: { model.profileDraft.setUnit($0, for: field) }))
    }
    private func hint(_ text: String) -> some View { Text(text).font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true) }
}

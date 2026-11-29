import Foundation

public enum HealthDomain: String, CaseIterable, Sendable {
    case diet = "饮食", activity = "体力活动", nicotine = "尼古丁暴露", sleep = "睡眠"
    case body = "体重指数", lipids = "血脂", glucose = "血糖", pressure = "血压"

    fileprivate var inputs: String {
        switch self {
        case .diet: "MEPA 饮食问卷"
        case .activity: "每周中等和高强度活动时间"
        case .nicotine: "烟草、电子烟及家中二手烟暴露"
        case .sleep: "平均每晚睡眠时长"
        case .body: "身高、体重及适用界值"
        case .lipids: "非 HDL 胆固醇及降脂治疗情况"
        case .glucose: "糖尿病史、HbA1c 或空腹血糖"
        case .pressure: "平均静息血压及降压治疗情况"
        }
    }
    public var icon: String {
        switch self {
        case .diet: "leaf"
        case .activity: "figure.walk"
        case .nicotine: "lungs"
        case .sleep: "moon"
        case .body: "scalemass"
        case .lipids: "drop"
        case .glucose: "testtube.2"
        case .pressure: "gauge.with.dots.needle.50percent"
        }
    }
}

public struct HealthComponent: Identifiable, Sendable {
    public let domain: HealthDomain
    public let points: Int?
    public let detail: String
    public let needsAssessment: Bool
    public var scoreLabel: String {
        if let points { return String(points) }
        return needsAssessment ? "需个体评估" : "暂未评分"
    }
    public var id: HealthDomain { domain }
}

public struct CardiovascularHealth: Sendable {
    public static let source = "Lloyd-Jones DM 等，Circulation 2022，表 2。DOI 10.1161/CIR.0000000000001078"
    public let components: [HealthComponent]
    public let ageMessage: String?
    public var completeCount: Int { components.compactMap(\.points).count }

    /// Bounds on the eight-item mean when only the clinically assessed BMI points are outstanding.
    public var pendingBMIRange: ClosedRange<Double>? {
        guard completeCount == 7, components.contains(where: { $0.needsAssessment }) else { return nil }
        let sum = Double(components.compactMap(\.points).reduce(0, +))
        return (sum / 8)...((sum + 100) / 8)
    }

    public var pendingDescription: String {
        if let ageMessage { return ageMessage }
        if let part = components.first(where: { $0.needsAssessment }) {
            return part.detail + (completeCount == 7 ? "。其余七项已评分。" : "。其余项目见评分明细。")
        }
        return "请查看评分明细，核对尚未评分的项目。"
    }

    public var total: Double? {
        guard ageMessage == nil, completeCount == HealthDomain.allCases.count else { return nil }
        return Double(components.compactMap(\.points).reduce(0, +)) / Double(components.count)
    }
    public var level: String? { total.map { $0 >= 80 ? "高水平" : ($0 >= 50 ? "中等水平" : "低水平") } }

    public init(_ profile: PersonalProfile) {
        let unavailable: String?
        if let age = profile.value(.age) {
            unavailable = age < 20 ? "此量表适用于 20 岁及以上人群。" : nil
        } else { unavailable = "填写年龄后可使用成人量表。" }
        ageMessage = unavailable
        components = HealthDomain.allCases.map { domain in
            let result = unavailable == nil ? Self.component(domain, profile) : (nil as Int?, domain.inputs)
            let needsAssessment = domain == .body && unavailable == nil && result.0 == nil && profile.bmi.map { $0 < 18.5 } == true
            return HealthComponent(domain: domain, points: result.0, detail: result.1, needsAssessment: needsAssessment)
        }
    }

    private static func treated(_ raw: Int, _ treatment: Answer, value: String, missing: String) -> (Int?, String) {
        if treatment == .unknown && raw > 0 { return (nil, value + " · " + missing) }
        return (max(0, raw - (treatment == .yes ? 20 : 0)), value + (treatment == .yes ? " · 治疗修正 −20，最低 0" : ""))
    }

    private static func component(_ domain: HealthDomain, _ p: PersonalProfile) -> (Int?, String) {
        switch domain {
        case .diet:
            guard let n = p.dietTotal else { return (nil, "填写 MEPA 饮食问卷或录入已有得分") }
            return (n >= 15 ? 100 : n >= 12 ? 80 : n >= 8 ? 50 : n >= 4 ? 25 : 0, "MEPA \(n)/16")
        case .activity:
            guard let m = p.value(.moderate), let v = p.value(.vigorous) else {
                return (nil, "需两类活动时长；没有的项目填 0")
            }
            let n = m + 2 * v
            return (n >= 150 ? 100 : n >= 120 ? 90 : n >= 90 ? 80 : n >= 60 ? 60 : n >= 30 ? 40 : n > 0 ? 20 : 0,
                    "中等强度当量 \(number(n)) 分钟/周")
        case .nicotine:
            let base: Int
            switch p.nicotine {
            case .unknown: return (nil, "需填写吸烟或吸入式尼古丁使用情况")
            case .never: base = 100
            case .quitLong: base = 75
            case .quitMedium: base = 50
            case .quitRecent, .inhaled: base = 25
            case .smoking: base = 0
            }
            if p.indoorSmoke == .unknown && base > 0 { return (nil, "需填写是否与室内吸烟者同住") }
            let exposed = p.indoorSmoke == .yes
            return (max(0, base - (exposed ? 20 : 0)), p.nicotine.rawValue + (exposed ? " · 室内二手烟修正 −20，最低 0" : ""))
        case .sleep:
            guard let n = p.value(.sleep) else { return (nil, "需平均每晚睡眠时长") }
            let score: Int
            switch n {
            case ..<4: score = 0
            case ..<5: score = 20
            case ..<6, 10...: score = 40
            case ..<7: score = 70
            case ..<9: score = 100
            default: score = 90
            }
            return (score, "平均每晚 \(number(n)) 小时")
        case .body:
            guard let n = p.bmi else { return (nil, "需身高和体重") }
            let description = "BMI \(number(n)) kg/m² · " + p.bmiReference.rawValue
            if n < 18.5 {
                if let assessed = p.value(.assessedBMI) {
                    return (Int(assessed), description + " · 采用录入的医生评定分值")
                }
                return (nil, description + " · 待医生结合病史评定此项")
            }
            if p.bmiReference == .asianPacific {
                return (n < 23 ? 100 : n < 25 ? 75 : n < 30 ? 50 : n < 35 ? 25 : 0, description)
            }
            return (n < 25 ? 100 : n < 30 ? 70 : n < 35 ? 30 : n < 40 ? 15 : 0, description)
        case .lipids:
            guard let value = p.value(.nonHDL) else { return (nil, "需非 HDL 胆固醇（总胆固醇减去 HDL）") }
            let n = standardized(value, unit: p.lipidUnit, factor: 38.67)
            let raw = n < 130 ? 100 : n < 160 ? 60 : n < 190 ? 40 : n < 220 ? 20 : 0
            return treated(raw, p.lipidTreatment, value: "非 HDL-C \(number(n)) mg/dL", missing: "需降脂用药情况")
        case .glucose:
            guard p.diabetes != .unknown else { return (nil, "需填写是否已确诊糖尿病") }
            if p.diabetes == .yes || p.glucoseSource == .a1c {
                guard let n = p.value(.a1c) else { return (nil, "需 HbA1c 百分比") }
                let description = "HbA1c \(number(n))%"
                if p.diabetes == .yes {
                    return (n < 7 ? 40 : n < 8 ? 30 : n < 9 ? 20 : n < 10 ? 10 : 0, description + " · 有糖尿病史")
                }
                guard n < 6.5 else { return (nil, description + " · 请核对糖尿病史并由医生确认") }
                return (n < 5.7 ? 100 : 60, description)
            }
            guard let value = p.value(.fasting) else { return (nil, "需空腹血糖") }
            let n = standardized(value, unit: p.glucoseUnit, factor: 18.0182)
            let description = "空腹血糖 \(number(n)) mg/dL"
            guard n < 126 else { return (nil, description + " · 请核对糖尿病史并由医生确认") }
            return (n < 100 ? 100 : 60, description)
        case .pressure:
            guard let s = p.value(.systolic), let d = p.value(.diastolic), s > d else { return (nil, "需静息平均收缩压和舒张压") }
            let raw = s >= 160 || d >= 100 ? 0 : s >= 140 || d >= 90 ? 25 : s >= 130 || d >= 80 ? 50 : s >= 120 ? 75 : 100
            return treated(raw, p.bpTreatment, value: "\(number(s))/\(number(d)) mmHg", missing: "需降压用药情况")
        }
    }

    private static func standardized(_ value: Double, unit: LabUnit, factor: Double) -> Double {
        let n = unit == .mg ? value : value * factor
        return (n * 1_000_000).rounded() / 1_000_000
    }
    private static func number(_ n: Double) -> String {
        n.formatted(.number.locale(Locale(identifier: "en_US_POSIX")).grouping(.never).precision(.fractionLength(0...2)))
    }
}

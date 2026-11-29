import Foundation

public enum ProfileNumber: String, CaseIterable, Sendable {
    case age, height, weight, assessedBMI, moderate, vigorous, sleep, mepa, systolic, diastolic, nonHDL, a1c, fasting

    public var label: String {
        switch self {
        case .age: "当前年龄"
        case .height: "身高"
        case .weight: "体重"
        case .assessedBMI: "医生评定的 BMI 分项分数"
        case .moderate: "中等强度活动"
        case .vigorous: "高强度活动"
        case .sleep: "平均每晚睡眠"
        case .mepa: "已完成的 MEPA 得分"
        case .systolic: "平均收缩压"
        case .diastolic: "平均舒张压"
        case .nonHDL: "非 HDL 胆固醇"
        case .a1c: "糖化血红蛋白 HbA1c"
        case .fasting: "空腹血糖"
        }
    }

    fileprivate func valid(_ n: Double) -> Bool {
        guard n.isFinite else { return false }
        switch self {
        case .age: return (0...125).contains(n) && n == n.rounded()
        case .height: return n > 0 && n <= 300
        case .weight: return n > 0 && n <= 800
        case .moderate, .vigorous: return (0...10080).contains(n)
        case .sleep: return (0...24).contains(n)
        case .assessedBMI: return (0...100).contains(n) && n == n.rounded()
        case .mepa: return (0...16).contains(n) && n == n.rounded()
        case .systolic, .diastolic: return n > 0 && n <= 400
        case .a1c: return n > 0 && n <= 40
        case .nonHDL, .fasting: return n > 0 && n <= 3000
        }
    }
}

public enum Answer: String, CaseIterable, Codable, Sendable {
    case unknown = "未填写", yes = "是", no = "否"
}
public enum ProfileSex: String, CaseIterable, Codable, Sendable {
    case unknown = "未填写", female = "女", male = "男", other = "其他或不便说明"
}
public enum NicotineUse: String, CaseIterable, Codable, Sendable {
    case unknown = "未填写", never = "从未吸烟", quitLong = "戒烟 ≥5 年", quitMedium = "戒烟 1 至不足 5 年"
    case quitRecent = "戒烟不足 1 年", inhaled = "目前仅使用电子烟等吸入式尼古丁", smoking = "目前吸食可燃烟草"
}
public enum BMIReference: String, CaseIterable, Codable, Sendable {
    case standard = "通用成人界值", asianPacific = "亚洲或太平洋血统界值"
}
public enum LabUnit: String, CaseIterable, Codable, Sendable {
    case mmol = "mmol/L", mg = "mg/dL"
}
public enum GlucoseSource: String, CaseIterable, Codable, Sendable {
    case a1c = "HbA1c", fasting = "空腹血糖"
}

public enum DietItem: String, CaseIterable, Sendable {
    case oliveOil = "橄榄油每天至少 2 份", leafy = "绿叶菜每周至少 7 份", vegetables = "其他蔬菜每天至少 2 份"
    case berries = "莓果每周至少 2 份", fruit = "其他水果每天至少 1 份", meat = "红肉及加工肉每周至多 3 份"
    case fish = "鱼或贝类每周至少 1 份", chicken = "鸡肉每周至多 5 份", cheese = "普通或全脂奶酪每周至多 4 份"
    case butter = "黄油或奶油每周至多 5 份", beans = "豆类每周至少 3 份", grains = "全谷物每天至少 3 份"
    case sweets = "市售甜点和糖果每周至多 4 份", nuts = "坚果每周至少 4 份", fastFood = "快餐每周至多 1 餐"
    case alcohol = "有饮酒，男性日均至多 2 标准杯、女性至多 1 杯"
}

public struct PersonalProfile: Codable, Equatable, Sendable {
    public var numbers: [String: String] = [:]
    public var sex: ProfileSex = .unknown
    public var nicotine: NicotineUse = .unknown
    public var indoorSmoke: Answer = .unknown
    public var lipidTreatment: Answer = .unknown
    public var bpTreatment: Answer = .unknown
    public var diabetes: Answer = .unknown
    public var bmiReference: BMIReference = .standard {
        didSet { if oldValue != bmiReference { numbers[ProfileNumber.assessedBMI.rawValue] = nil } }
    }
    public var lipidUnit: LabUnit = .mmol
    public var glucoseUnit: LabUnit = .mmol
    public var glucoseSource: GlucoseSource = .a1c
    public var dietAnswers: [String: Bool] = [:]
    public var history = ""
    public var medications = ""
    public var context = ""
    public var updatedAt: Date?

    public init() {}

    public subscript(_ field: ProfileNumber) -> String {
        get { numbers[field.rawValue] ?? "" }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let oldValue = value(field)
            numbers[field.rawValue] = trimmed.isEmpty ? nil : trimmed
            if [.height, .weight, .age].contains(field), value(field) != oldValue {
                numbers[ProfileNumber.assessedBMI.rawValue] = nil
            }
        }
    }

    public func value(_ field: ProfileNumber) -> Double? {
        guard let n = Double(self[field].precomposedStringWithCompatibilityMapping.replacingOccurrences(of: ",", with: ".")),
              field.valid(n) else { return nil }
        if field == .nonHDL, lipidUnit == .mmol, n * 38.67 > 3000 { return nil }
        if field == .fasting, glucoseUnit == .mmol, n * 18.0182 > 3000 { return nil }
        return n
    }

    public func unit(_ field: ProfileNumber) -> String {
        switch field {
        case .age: "岁"
        case .height: "cm"
        case .weight: "kg"
        case .assessedBMI: "/ 100"
        case .moderate, .vigorous: "分钟/周"
        case .sleep: "小时"
        case .mepa: "/ 16"
        case .systolic, .diastolic: "mmHg"
        case .nonHDL: lipidUnit.rawValue
        case .a1c: "%"
        case .fasting: glucoseUnit.rawValue
        }
    }

    // Change the display unit and preserve the measured quantity.
    public mutating func setUnit(_ unit: LabUnit, for field: ProfileNumber) {
        guard field == .nonHDL || field == .fasting else { return }
        let old = field == .nonHDL ? lipidUnit : glucoseUnit
        guard unit != old else { return }
        let factor = field == .nonHDL ? 38.67 : 18.0182
        if let n = value(field) {
            let converted = unit == .mg ? n * factor : n / factor
            self[field] = converted.formatted(.number.locale(Locale(identifier: "en_US_POSIX")).grouping(.never).precision(.fractionLength(0...9)))
        }
        if field == .nonHDL { lipidUnit = unit } else { glucoseUnit = unit }
    }

    public var validationError: String? {
        if let first = ProfileNumber.allCases.first(where: { !self[$0].isEmpty && value($0) == nil }) {
            return "请检查「" + first.label + "」的数值和单位。"
        }
        if let s = value(.systolic), let d = value(.diastolic), d >= s { return "请检查血压，收缩压应高于舒张压。" }
        if (value(.moderate) ?? 0) + (value(.vigorous) ?? 0) > 10080 { return "两类活动时长合计超过一周，请核对。" }
        if [history, medications, context].contains(where: { $0.count > 800 }) { return "每个文字栏最多可保存 800 字。" }
        return nil
    }

    public var dietTotal: Int? {
        if let recorded = value(.mepa) { return Int(recorded) }
        let answers = DietItem.allCases.compactMap { dietAnswers[$0.rawValue] }
        return answers.count == DietItem.allCases.count ? answers.filter { $0 }.count : nil
    }

    public var bmi: Double? {
        guard let h = value(.height), let w = value(.weight) else { return nil }
        return w / pow(h / 100, 2)
    }
}

public struct PersonalProfileStore: Sendable {
    public let directory: URL
    public init(directory: URL) { self.directory = directory }

    public func load() throws -> PersonalProfile {
        let url = directory.appendingPathComponent("profile.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return PersonalProfile() }
        let profile = try JSONDecoder().decode(PersonalProfile.self, from: Data(contentsOf: url))
        guard profile.validationError == nil else { throw CocoaError(.fileReadCorruptFile) }
        return profile
    }

    public func save(_ profile: PersonalProfile) throws {
        guard profile.validationError == nil else { throw CocoaError(.validationMissingMandatoryProperty) }
        try PrivateLocalFile.write(profile, in: directory, named: "profile.json")
    }
}

enum PrivateLocalFile {
    static func write<T: Encodable>(_ value: T, in directory: URL, named name: String) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let url = directory.appendingPathComponent(name)
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

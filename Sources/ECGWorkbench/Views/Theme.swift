import AppKit
import ECGCore
import SwiftUI

enum Theme {
    static let background = dynamic(0xF2F3EF, 0x191E1B)
    static let surface = dynamic(0xFCFCF9, 0x242925)
    static let inset = dynamic(0xF6F7F3, 0x202521)
    static let line = dynamic(0xDCE1D9, 0x3B433D)
    static let ink = dynamic(0x28322D, 0xE9EDE6)
    static let muted = dynamic(0x5C665F, 0xAFBBB1)
    static let accent = dynamic(0x4B6558, 0xB3C7B7)
    static let accentWash = dynamic(0xDEE6DC, 0x354138)
    static let accentInk = dynamic(0x374C3F, 0xDFE8DC)
    static let slate = dynamic(0x52677A, 0xAEBECB)
    static let sage = dynamic(0x4C6957, 0xB0C6B5)
    static let ochre = dynamic(0x786338, 0xCFBB91)
    static let clay = dynamic(0x855E50, 0xD3B7A7)
    static let trace = dynamic(0x35423D, 0xDCE5DE)
    static let grid = dynamic(0xE7EBE4, 0x303832)
    static let majorGrid = dynamic(0xD5DDD4, 0x455148)
    static let sageWash = dynamic(0xE2E9E0, 0x354039)
    static let sandWash = dynamic(0xEBE6DC, 0x413D34)
    static let clayWash = dynamic(0xECE3DC, 0x423832)
    static let slateWash = dynamic(0xE1E7E9, 0x333E44)
    static let sidebar = Color(red: 0.185, green: 0.214, blue: 0.197)
    static let sideText = Color(red: 0.79, green: 0.82, blue: 0.79)
    static let sidelight = Color(red: 0.81, green: 0.85, blue: 0.80)
    static let sideStatus = Color(red: 0.68, green: 0.77, blue: 0.67)
    static let sideWarning = Color(red: 0.84, green: 0.74, blue: 0.59)

    static func landmark(_ point: Landmark) -> Color {
        switch point {
        case .pPeak, .pOnset: sage
        case .rPeak, .qrsOnset, .qrsEnd: slate
        case .tPeak, .tEnd: clay
        }
    }

    static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: Double((hex >> 16) & 255) / 255,
                           green: Double((hex >> 8) & 255) / 255,
                           blue: Double(hex & 255) / 255, alpha: 1)
        })
    }
}

extension View {
    func card(_ radius: CGFloat = 18, fill: Color = Theme.surface) -> some View {
        background(fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.line.opacity(0.82), lineWidth: 0.8) }
    }
}

struct PanelTitle: View {
    let title: String
    let detail: String?
    init(_ title: String, detail: String? = nil) { self.title = title; self.detail = detail }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 17, weight: .semibold))
            if let detail { Text(detail).font(.system(size: 11)).foregroundStyle(Theme.muted) }
        }
    }
}

struct PillButtonStyle: ButtonStyle {
    var primary = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 13).padding(.vertical, 8)
            .foregroundStyle(primary ? Theme.surface : Theme.ink)
            .background(primary ? Theme.ink : Theme.surface, in: Capsule())
            .overlay { Capsule().strokeBorder(primary ? .clear : Theme.line, lineWidth: 1) }
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct ToneDot: View {
    let color: Color
    let title: String
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title).font(.system(size: 11, weight: .medium))
        }.fixedSize()
    }
}

func formatted(_ value: Double?, decimals: Int = 0) -> String {
    guard let value, value.isFinite else { return "—" }
    return value.formatted(.number.precision(.fractionLength(decimals)))
}

// Select the SwiftUI property wrapper on SDKs that also declare a State macro.
typealias ViewState<Value> = State<Value>

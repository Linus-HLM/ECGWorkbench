import Foundation

/// Extract only user-visible JSON string values, including the one still arriving.
enum StreamingDraft {
    private static let titles = ["summary": "概述", "evidence": "依据", "suggestions": "建议", "limitations": "局限"]
    private static let strings = try! NSRegularExpression(pattern: #""((?:\\.|[^"\\])*)(?:"|\\?$)"#)

    static func render(_ json: String) -> String {
        let source = json as NSString
        var sections = [String]()
        var field: String?
        var inList = false
        var previousEnd = 0
        strings.enumerateMatches(in: json, range: NSRange(location: 0, length: source.length)) { match, _, _ in
            guard let match else { return }
            let prefix = source.substring(with: NSRange(location: previousEnd, length: match.range.location - previousEnd))
            previousEnd = NSMaxRange(match.range)
            if prefix.contains("]") { inList = false }
            if prefix.contains("[") { inList = true }
            let raw = source.substring(with: match.range(at: 1))
            if !inList && !prefix.contains(":") {
                field = titles[raw]
                return
            }
            guard let field else { return }
            // An incomplete JSON escape is withheld until its remaining bytes arrive.
            var literal = raw
            var value: String?
            for _ in 0...12 {
                value = try? JSONDecoder().decode(String.self, from: Data(("\"" + literal + "\"").utf8))
                if value != nil || literal.isEmpty { break }
                literal.removeLast()
            }
            guard let value, !value.isEmpty else { return }
            if prefix.contains(":") { sections.append(field) }
            sections.append(value)
        }
        return sections.joined(separator: "\n")
    }
}

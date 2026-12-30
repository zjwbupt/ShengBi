import Foundation

/// 词库文件：一行一个常用词；`错词 => 正词` 表示识别后替换。
struct Vocabulary: Equatable {
    var hotwords: [String] = []
    var replacements: [(from: String, to: String)] = []

    static func == (a: Self, b: Self) -> Bool {
        a.hotwords == b.hotwords && a.replacements.map { [$0.from, $0.to] } == b.replacements.map { [$0.from, $0.to] }
    }

    init(text: String) {
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if let r = line.range(of: "=>") {
                let from = line[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
                let to = line[r.upperBound...].trimmingCharacters(in: .whitespaces)
                if !from.isEmpty { replacements.append((from, to)) }
            } else {
                hotwords.append(line)
            }
        }
    }

    /// 引擎用英文逗号分隔热词，所以词里不能带逗号。
    var hotwordString: String {
        hotwords.map { $0.replacingOccurrences(of: ",", with: " ") }.joined(separator: ",")
    }

    func apply(to text: String) -> String {
        let replaced = replacements.reduce(text) {
            // 模型有时会在中英文之间加空格，“T 三”也要能匹配“T三”。
            $0.replacingOccurrences(of: Self.pattern($1.from), with: NSRegularExpression.escapedTemplate(for: $1.to),
                                    options: [.regularExpression, .caseInsensitive])
        }
        return hotwords.reduce(replaced, Self.normalize)
    }

    /// 忽略字符之间空格的正则。
    private static func pattern(_ s: String) -> String {
        s.filter { !$0.isWhitespace }.map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "\\s?")
    }

    /// 英文常用词统一成词库里的写法：“Git Hub”“github” → “GitHub”。
    private static func normalize(_ text: String, _ word: String) -> String {
        let letters = word.filter { !$0.isWhitespace }
        guard letters.count > 1, letters.allSatisfy(\.isASCII) else { return text }
        return text.replacingOccurrences(of: "(?<![A-Za-z0-9])\(pattern(word))(?![A-Za-z0-9])",
                                         with: NSRegularExpression.escapedTemplate(for: word),
                                         options: [.regularExpression, .caseInsensitive])
    }

    static let template = """
    # 声笔词库（保存后立即生效）
    #
    # 1) 一行写一个常用词，识别时会优先往这些词上靠，写法也会统一：
    T3 Code
    macOS
    GitHub
    Pull Request
    Claude Code
    #
    # 2) 总是认错的词，用 => 强制替换：
    T三 => T3

    """
}

enum TextJoiner {
    /// 拼接多段识别结果：英文之间补空格，中文直接相连。
    static func join(_ parts: [String]) -> String {
        var out = ""
        for p in parts.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !p.isEmpty {
            if let a = out.unicodeScalars.last, let b = p.unicodeScalars.first,
               a.isASCII, b.isASCII, !CharacterSet.whitespaces.contains(a) { out += " " }
            out += p
        }
        return out
    }
}

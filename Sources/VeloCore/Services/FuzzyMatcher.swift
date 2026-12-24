import Foundation

/// 模糊匹配与中文拼音索引工具
public enum FuzzyMatcher {
    /// 将中文字符串转换为无音调小写拼音及首字母缩写
    public static func pinyinForms(for text: String) -> (full: String, initials: String) {
        let hasCJK = text.unicodeScalars.contains { $0.value >= 0x4E00 && $0.value <= 0x9FFF }
        guard hasCJK else {
            let lower = text.lowercased()
            return (lower, initials(of: lower))
        }

        let mutable = NSMutableString(string: text) as CFMutableString
        CFStringTransform(mutable, nil, kCFStringTransformToLatin, false)
        CFStringTransform(mutable, nil, kCFStringTransformStripDiacritics, false)
        let latin = (mutable as String).lowercased()
        let words = latin.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        let full = words.joined()
        let abbr = words.compactMap { $0.first.map(String.init) }.joined()
        return (full, abbr)
    }

    public static func initials(of text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace || $0 == "-" || $0 == "_" || $0 == "." })
            .compactMap { $0.first.map { String($0).lowercased() } }
            .joined()
    }

    /// 返回匹配得分（nil 表示未匹配，得分越高越相关）
    public static func score(query rawQuery: String, target rawTarget: String, aliases: [String] = []) -> Double? {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return 0 }

        var best = scoreSingle(query: query, candidate: rawTarget.lowercased())
        for alias in aliases {
            if let s = scoreSingle(query: query, candidate: alias.lowercased()) {
                best = max(best ?? -1, s * 0.96)
            }
        }
        return best
    }

    private static func scoreSingle(query: String, candidate: String) -> Double? {
        guard !candidate.isEmpty else { return nil }
        if candidate == query { return 120 }
        if candidate.hasPrefix(query) {
            return 100 - min(20, Double(candidate.count - query.count) * 0.5)
        }
        if let range = candidate.range(of: query) {
            let idx = candidate.distance(from: candidate.startIndex, to: range.lowerBound)
            let isWordStart = idx == 0 || !candidate[candidate.index(before: range.lowerBound)].isLetter
            return (isWordStart ? 86 : 72) - min(20, Double(idx) * 0.8)
        }

        // 子序列模糊匹配
        let qChars = Array(query)
        let cChars = Array(candidate)
        var qi = 0
        var lastMatch = -1
        var consecutive = 0
        var total = 0.0

        for ci in 0..<cChars.count where qi < qChars.count {
            if cChars[ci] == qChars[qi] {
                var bonus = 4.0
                if ci == 0 || cChars[ci - 1] == " " || cChars[ci - 1] == "-" || cChars[ci - 1] == "_" {
                    bonus += 6.0
                }
                if lastMatch + 1 == ci {
                    consecutive += 1
                    bonus += Double(consecutive) * 3.0
                } else {
                    consecutive = 0
                }
                total += bonus
                lastMatch = ci
                qi += 1
            }
        }

        guard qi == qChars.count else { return nil }
        let density = Double(query.count) / Double(max(candidate.count, 1))
        return min(68.0, 28.0 + total * 0.6 + density * 15.0)
    }
}

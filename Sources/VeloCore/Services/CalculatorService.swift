import Foundation

/// 计算结果模型
public struct CalcResult {
    public let expression: String
    public let formatted: String
    public let details: [(String, String)]
}

/// 安全数学求值器、单位换算、进制与时间戳转换
public enum CalculatorService {
    private static let formatterLock = NSLock()
    private static let dateTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        f.locale = Locale(identifier: "zh_CN")
        return f
    }()
    private static let isoFormatter = ISO8601DateFormatter()
    private static let numberFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.numberStyle = .decimal
        f.maximumFractionDigits = 8
        f.minimumFractionDigits = 0
        f.usesGroupingSeparator = true
        return f
    }()
    private static let dateLikeRegex = try! NSRegularExpression(pattern: #"^\d{4}[-/]\d{1,2}[-/]\d{1,2}$"#)
    private static let piWordRegex = try! NSRegularExpression(pattern: #"\bpi\b"#, options: .caseInsensitive)
    private static let unitRegex = try! NSRegularExpression(
        pattern: #"^\s*(-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)\s*([a-zA-Z°]+)\s+(?:to|in|->|=)\s*([a-zA-Z°]+)\s*$"#,
        options: .caseInsensitive
    )

    public static func evaluate(_ raw: String) -> CalcResult? {
        let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return nil }

        // 排除日期字面量（如 2026-12-25），避免误算为减法
        let nsRange = NSRange(input.startIndex..., in: input)
        if dateLikeRegex.firstMatch(in: input, range: nsRange) != nil {
            return nil
        }

        if let conv = evaluateTimestamp(input) { return conv }
        if let conv = evaluateBaseConversion(input) { return conv }
        if let conv = evaluateColor(input) { return conv }
        if let conv = evaluateUnitConversion(input) { return conv }
        if let math = evaluateMathExpression(input) { return math }
        return nil
    }

    // MARK: - 时间戳互转

    private static func evaluateTimestamp(_ input: String) -> CalcResult? {
        let lower = input.lowercased()
        if lower == "ts" || lower == "timestamp" || lower == "now" {
            let now = Date()
            let sec = Int64(now.timeIntervalSince1970)
            let ms = Int64(now.timeIntervalSince1970 * 1000)
            formatterLock.lock()
            let text = dateTimeFormatter.string(from: now)
            formatterLock.unlock()
            return CalcResult(
                expression: input,
                formatted: "\(sec)",
                details: [
                    ("秒级时间戳", "\(sec)"),
                    ("毫秒时间戳", "\(ms)"),
                    ("本地时间", text)
                ]
            )
        }

        // 10 位秒或 13 位毫秒纯数字且落在合理年代范围（2001~2100）
        if input.allSatisfy({ $0.isNumber }) && (input.count == 10 || input.count == 13),
           let num = Int64(input) {
            let seconds = input.count == 13 ? Double(num) / 1000.0 : Double(num)
            guard seconds >= 978_307_200 && seconds <= 4_102_444_800 else { return nil }
            let date = Date(timeIntervalSince1970: seconds)
            formatterLock.lock()
            let utc = isoFormatter.string(from: date)
            let text = dateTimeFormatter.string(from: date)
            formatterLock.unlock()
            return CalcResult(
                expression: input,
                formatted: text,
                details: [
                    ("本地时间", text),
                    ("ISO 8601", utc),
                    ("单位", input.count == 13 ? "毫秒时间戳" : "秒级时间戳")
                ]
            )
        }

        return nil
    }

    // MARK: - 进制转换

    private static func evaluateBaseConversion(_ input: String) -> CalcResult? {
        let trimmed = input.lowercased()
        let value: UInt64?
        let source: String
        if trimmed.hasPrefix("0x") && trimmed.count > 2 {
            value = UInt64(trimmed.dropFirst(2), radix: 16)
            source = "十六进制"
        } else if trimmed.hasPrefix("0b") && trimmed.count > 2 {
            value = UInt64(trimmed.dropFirst(2), radix: 2)
            source = "二进制"
        } else if trimmed.hasPrefix("0o") && trimmed.count > 2 {
            value = UInt64(trimmed.dropFirst(2), radix: 8)
            source = "八进制"
        } else {
            return nil
        }
        guard let v = value else { return nil }
        return CalcResult(
            expression: input,
            formatted: "\(v)",
            details: [
                ("来源进制", source),
                ("十进制 DEC", "\(v)"),
                ("十六进制 HEX", "0x\(String(v, radix: 16, uppercase: true))"),
                ("二进制 BIN", "0b\(String(v, radix: 2))"),
                ("八进制 OCT", "0o\(String(v, radix: 8))")
            ]
        )
    }

    // MARK: - 颜色 HEX -> RGB

    private static func evaluateColor(_ input: String) -> CalcResult? {
        guard input.hasPrefix("#") else { return nil }
        var hex = String(input.dropFirst())
        if hex.count == 3 {
            hex = hex.map { "\($0)\($0)" }.joined()
        }
        guard hex.count == 6, let rgb = UInt32(hex, radix: 16) else { return nil }
        let r = Int((rgb >> 16) & 0xFF)
        let g = Int((rgb >> 8) & 0xFF)
        let b = Int(rgb & 0xFF)
        let rgbText = "rgb(\(r), \(g), \(b))"
        return CalcResult(
            expression: input,
            formatted: rgbText,
            details: [
                ("HEX", "#\(hex.uppercased())"),
                ("RGB", rgbText),
                ("SwiftUI", String(format: "Color(red: %.3f, green: %.3f, blue: %.3f)", Double(r) / 255, Double(g) / 255, Double(b) / 255))
            ]
        )
    }

    // MARK: - 常用单位换算

    private static func evaluateUnitConversion(_ input: String) -> CalcResult? {
        let nsRange = NSRange(input.startIndex..., in: input)
        guard let match = unitRegex.firstMatch(in: input, range: nsRange),
              let valRange = Range(match.range(at: 1), in: input),
              let fromRange = Range(match.range(at: 2), in: input),
              let toRange = Range(match.range(at: 3), in: input),
              let value = Double(input[valRange]), value.isFinite else {
            return nil
        }

        let from = input[fromRange].lowercased()
        let to = input[toRange].lowercased()

        if let temp = convertTemperature(value, from: from, to: to) {
            let text = formatNumber(temp) + " " + to.uppercased()
            return CalcResult(expression: input, formatted: text, details: [("换算结果", text), ("类别", "温度")])
        }

        let lengthFactors: [String: Double] = [
            "mm": 0.001, "cm": 0.01, "m": 1, "km": 1000,
            "in": 0.0254, "ft": 0.3048, "yd": 0.9144, "mi": 1609.344
        ]
        if let converted = convertLinear(value, from: from, to: to, factors: lengthFactors) {
            let text = "\(formatNumber(converted)) \(to)"
            return CalcResult(expression: input, formatted: text, details: [("换算结果", text), ("类别", "长度")])
        }

        let weightFactors: [String: Double] = [
            "mg": 0.001, "g": 1, "kg": 1000, "t": 1_000_000,
            "oz": 28.349523125, "lb": 453.59237, "lbs": 453.59237
        ]
        if let converted = convertLinear(value, from: from, to: to, factors: weightFactors) {
            let text = "\(formatNumber(converted)) \(to)"
            return CalcResult(expression: input, formatted: text, details: [("换算结果", text), ("类别", "重量")])
        }

        let dataFactors: [String: Double] = [
            "b": 1, "kb": 1024, "mb": 1024 * 1024,
            "gb": 1024 * 1024 * 1024, "tb": 1024 * 1024 * 1024 * 1024
        ]
        if let converted = convertLinear(value, from: from, to: to, factors: dataFactors) {
            let text = "\(formatNumber(converted)) \(to.uppercased())"
            return CalcResult(expression: input, formatted: text, details: [("换算结果", text), ("类别", "存储容量")])
        }

        return nil
    }

    private static func convertLinear(_ value: Double, from: String, to: String, factors: [String: Double]) -> Double? {
        guard let f = factors[from], let t = factors[to] else { return nil }
        return value * f / t
    }

    private static func convertTemperature(_ value: Double, from: String, to: String) -> Double? {
        let f = from.replacingOccurrences(of: "°", with: "")
        let t = to.replacingOccurrences(of: "°", with: "")
        let celsius: Double
        switch f {
        case "c": celsius = value
        case "f": celsius = (value - 32) * 5 / 9
        case "k": celsius = value - 273.15
        default: return nil
        }
        switch t {
        case "c": return celsius
        case "f": return celsius * 9 / 5 + 32
        case "k": return celsius + 273.15
        default: return nil
        }
    }

    // MARK: - 递归下降数学表达式求值

    private static func evaluateMathExpression(_ input: String) -> CalcResult? {
        var normalized = input
            .replacingOccurrences(of: "×", with: "*")
            .replacingOccurrences(of: "÷", with: "/")
            .replacingOccurrences(of: "（", with: "(")
            .replacingOccurrences(of: "）", with: ")")
            .replacingOccurrences(of: "π", with: "(\(Double.pi))")

        // 仅按词边界替换 pi / PI，避免污染 api+1 等标识符
        let range = NSRange(normalized.startIndex..., in: normalized)
        normalized = piWordRegex.stringByReplacingMatches(in: normalized, range: range, withTemplate: "(\(Double.pi))")

        let allowedOperators = CharacterSet(charactersIn: "+-*/^%()")
        let hasOperatorOrFunc = normalized.rangeOfCharacter(from: allowedOperators) != nil
            || ["sqrt", "sin", "cos", "tan", "log", "ln", "abs", "round", "floor", "ceil"].contains(where: { normalized.lowercased().hasPrefix($0) })
            || normalized.range(of: #"\d[eE][+-]?\d"#, options: .regularExpression) != nil
        guard hasOperatorOrFunc else { return nil }
        if normalized.hasPrefix("/") || normalized.hasPrefix("~") { return nil }
        guard normalized.rangeOfCharacter(from: .decimalDigits) != nil else { return nil }

        var parser = MathParser(normalized)
        guard let result = parser.parseExpression(), parser.isAtEnd, result.isFinite else {
            return nil
        }

        let formatted = formatNumber(result)
        var details: [(String, String)] = [
            ("表达式", input),
            ("结果", formatted)
        ]
        if result == floor(result), abs(result) < Double(Int64.max / 2), result >= 0 {
            let intVal = UInt64(result)
            details.append(("HEX", "0x\(String(intVal, radix: 16, uppercase: true))"))
            if intVal < 65536 {
                details.append(("BIN", "0b\(String(intVal, radix: 2))"))
            }
        }
        return CalcResult(expression: input, formatted: formatted, details: details)
    }

    public static func formatNumber(_ value: Double) -> String {
        if value == 0 { return "0" }
        if abs(value) >= 1e15 || (abs(value) < 1e-6 && abs(value) > 0) {
            return String(format: "%.6g", value)
        }
        formatterLock.lock()
        defer { formatterLock.unlock() }
        return numberFormatter.string(from: NSNumber(value: value)) ?? String(format: "%g", value)
    }
}

private struct MathParser {
    private let chars: [Character]
    private var index = 0

    init(_ input: String) {
        self.chars = Array(input)
    }

    var isAtEnd: Bool {
        var idx = index
        while idx < chars.count && chars[idx].isWhitespace {
            idx += 1
        }
        return idx >= chars.count
    }

    mutating func parseExpression() -> Double? {
        guard var left = parseTerm() else { return nil }
        while true {
            skipSpaces()
            guard index < chars.count else { break }
            let op = chars[index]
            if op == "+" || op == "-" {
                index += 1
                guard let right = parseTerm() else { return nil }
                left = op == "+" ? left + right : left - right
            } else {
                break
            }
        }
        return left
    }

    private mutating func parseTerm() -> Double? {
        guard var left = parseUnary() else { return nil }
        while true {
            skipSpaces()
            guard index < chars.count else { break }
            let op = chars[index]
            if op == "*" || op == "/" || op == "%" {
                index += 1
                guard let right = parseUnary() else { return nil }
                if op == "*" {
                    left *= right
                } else if op == "/" {
                    guard right != 0 else { return nil }
                    left /= right
                } else {
                    guard right != 0 else { return nil }
                    left = left.truncatingRemainder(dividingBy: right)
                }
            } else {
                break
            }
        }
        return left
    }

    // 一元正负号优先级低于幂运算，使 -2^2 == -(2^2) == -4
    private mutating func parseUnary() -> Double? {
        skipSpaces()
        guard index < chars.count else { return nil }
        if chars[index] == "+" {
            index += 1
            return parseUnary()
        }
        if chars[index] == "-" {
            index += 1
            guard let v = parseUnary() else { return nil }
            return -v
        }
        return parsePower()
    }

    private mutating func parsePower() -> Double? {
        guard let base = parsePrimary() else { return nil }
        skipSpaces()
        if index < chars.count && chars[index] == "^" {
            index += 1
            guard let exp = parseUnary() else { return nil }
            let value = pow(base, exp)
            return value.isFinite ? value : nil
        }
        return base
    }

    private mutating func parsePrimary() -> Double? {
        skipSpaces()
        guard index < chars.count else { return nil }

        if chars[index] == "(" {
            index += 1
            guard let value = parseExpression() else { return nil }
            skipSpaces()
            guard index < chars.count && chars[index] == ")" else { return nil }
            index += 1
            return applyTrailingPercent(value)
        }

        if chars[index].isLetter {
            let start = index
            while index < chars.count && chars[index].isLetter {
                index += 1
            }
            let ident = String(chars[start..<index]).lowercased()
            skipSpaces()
            if ident == "e" { return M_E }
            guard index < chars.count && chars[index] == "(" else { return nil }
            index += 1
            guard let arg = parseExpression() else { return nil }
            skipSpaces()
            guard index < chars.count && chars[index] == ")" else { return nil }
            index += 1
            let val: Double?
            switch ident {
            case "sqrt": val = arg >= 0 ? sqrt(arg) : nil
            case "sin": val = sin(arg)
            case "cos": val = cos(arg)
            case "tan": val = tan(arg)
            case "log": val = arg > 0 ? log10(arg) : nil
            case "ln": val = arg > 0 ? log(arg) : nil
            case "abs": val = abs(arg)
            case "round": val = round(arg)
            case "floor": val = floor(arg)
            case "ceil": val = ceil(arg)
            default: val = nil
            }
            guard let v = val else { return nil }
            return applyTrailingPercent(v)
        }

        let start = index
        var hasDot = false
        var hasExp = false
        while index < chars.count {
            let ch = chars[index]
            if ch.isNumber {
                index += 1
            } else if ch == "." && !hasDot && !hasExp {
                hasDot = true
                index += 1
            } else if (ch == "e" || ch == "E") && !hasExp && index > start {
                let next = index + 1
                guard next < chars.count else { break }
                if chars[next].isNumber {
                    hasExp = true
                    index += 1
                } else if (chars[next] == "+" || chars[next] == "-"),
                          next + 1 < chars.count, chars[next + 1].isNumber {
                    hasExp = true
                    index += 2
                } else {
                    break
                }
            } else {
                break
            }
        }
        guard index > start else { return nil }
        let raw = String(chars[start..<index])
        guard let value = Double(raw) else { return nil }
        return applyTrailingPercent(value)
    }

    // 仅在后面不是操作数且不是幂运算时把 % 视为百分号
    private mutating func applyTrailingPercent(_ value: Double) -> Double {
        let saved = index
        skipSpaces()
        if index < chars.count && chars[index] == "%" {
            let next = index + 1
            var look = next
            while look < chars.count && chars[look].isWhitespace { look += 1 }
            let isModulo = look < chars.count && (chars[look].isNumber || chars[look] == "(" || chars[look].isLetter)
            if !isModulo {
                index = next
                return value / 100.0
            }
        }
        index = saved
        return value
    }

    private mutating func skipSpaces() {
        while index < chars.count && chars[index].isWhitespace {
            index += 1
        }
    }
}

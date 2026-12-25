import Foundation

/// 网页搜索模板与 URL 识别服务
public enum WebSearchService {
    private static let formatterLock = NSLock()
    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()
    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()
    private static let dateTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    // 常见源码与文档扩展名，避免被 detectURL 误判为域名
    private static let nonDomainExtensions: Set<String> = [
        "swift", "js", "ts", "tsx", "jsx", "mjs", "cjs", "json", "md", "markdown",
        "py", "rb", "go", "rs", "java", "kt", "c", "cpp", "h", "hpp", "m", "mm",
        "yaml", "yml", "toml", "xml", "plist", "txt", "log", "csv", "sql", "sh",
        "zsh", "bash", "png", "jpg", "jpeg", "gif", "svg", "webp", "pdf", "zip",
        "tar", "gz", "dmg", "pkg", "app", "vue", "css", "scss", "less", "lock"
    ]

    private static let domainRegex = try! NSRegularExpression(
        pattern: #"^[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)+(?::(\d{1,5}))?(?:[/?#].*)?$"#
    )
    private static let localhostRegex = try! NSRegularExpression(
        pattern: #"^localhost(?::(\d{1,5}))?(?:[/?#].*)?$"#,
        options: .caseInsensitive
    )

    public static func isAllowedWebURL(_ urlString: String) -> Bool {
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else {
            return false
        }
        return true
    }

    public static func detectURL(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(" ") else { return nil }

        if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
            return isAllowedWebURL(trimmed) ? trimmed : nil
        }

        let range = NSRange(trimmed.startIndex..., in: trimmed)
        if let match = localhostRegex.firstMatch(in: trimmed, range: range) {
            if let portRange = Range(match.range(at: 1), in: trimmed),
               let port = Int(trimmed[portRange]), !(1...65535).contains(port) {
                return nil
            }
            let candidate = "http://\(trimmed)"
            return isAllowedWebURL(candidate) ? candidate : nil
        }

        if let match = domainRegex.firstMatch(in: trimmed, range: range) {
            if let portRange = Range(match.range(at: 1), in: trimmed),
               let port = Int(trimmed[portRange]), !(1...65535).contains(port) {
                return nil
            }
            // 校验 TLD 为至少 2 位纯字母且不在常见文件扩展名中
            let hostPart = trimmed.split(whereSeparator: { $0 == "/" || $0 == "?" || $0 == "#" || $0 == ":" }).first.map(String.init) ?? trimmed
            guard let tld = hostPart.split(separator: ".").last?.lowercased(),
                  tld.count >= 2,
                  tld.allSatisfy({ $0.isLetter && $0.isASCII }),
                  !nonDomainExtensions.contains(tld) else {
                return nil
            }
            let candidate = "https://\(trimmed)"
            return isAllowedWebURL(candidate) ? candidate : nil
        }

        return nil
    }

    public static func buildURL(engine: WebSearchEngine, query: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+#?/;:@$'(),!*")
        let encoded = query.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        return engine.urlTemplate.replacingOccurrences(of: "{query}", with: encoded)
    }

    /// 展开 Snippet 中的动态占位符（单遍扫描，避免剪贴板内容被二次展开）
    public static func expandSnippet(_ content: String, clipboardText: String = "") -> String {
        let now = Date()
        formatterLock.lock()
        let dateText = dateFormatter.string(from: now)
        let timeText = timeFormatter.string(from: now)
        let dtText = dateTimeFormatter.string(from: now)
        formatterLock.unlock()

        let ts = "\(Int64(now.timeIntervalSince1970))"
        let tsms = "\(Int64(now.timeIntervalSince1970 * 1000))"

        var result = ""
        var index = content.startIndex
        while index < content.endIndex {
            let ch = content[index]
            if ch == "{" {
                let afterOpen = content.index(after: index)
                if let close = content[afterOpen...].firstIndex(of: "}") {
                    let key = String(content[afterOpen..<close])
                    let replacement: String?
                    switch key {
                    case "date": replacement = dateText
                    case "time": replacement = timeText
                    case "datetime": replacement = dtText
                    case "uuid": replacement = UUID().uuidString.lowercased()
                    case "timestamp": replacement = ts
                    case "timestamp_ms": replacement = tsms
                    case "clipboard": replacement = clipboardText
                    default: replacement = nil
                    }
                    if let replacement {
                        result += replacement
                        index = content.index(after: close)
                        continue
                    }
                }
            }
            result.append(ch)
            index = content.index(after: index)
        }
        return result
    }
}

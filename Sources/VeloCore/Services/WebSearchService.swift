import Foundation

/// 网页搜索模板与 URL 识别服务
public enum WebSearchService {
    public static func detectURL(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(" ") else { return nil }
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            return URL(string: trimmed) != nil ? trimmed : nil
        }
        let domainPattern = #"^[a-zA-Z0-9-]+(\.[a-zA-Z0-9-]+)+(/.*)?$"#
        if trimmed.range(of: domainPattern, options: .regularExpression) != nil {
            let candidate = "https://\(trimmed)"
            return URL(string: candidate) != nil ? candidate : nil
        }
        if trimmed.hasPrefix("localhost:") || trimmed == "localhost" {
            return "http://\(trimmed)"
        }
        return nil
    }

    public static func buildURL(engine: WebSearchEngine, query: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+#?/;:")
        let encoded = query.addingPercentEncoding(withAllowedCharacters: allowed) ?? query
        return engine.urlTemplate.replacingOccurrences(of: "{query}", with: encoded)
    }

    /// 展开 Snippet 中的动态占位符
    public static func expandSnippet(_ content: String, clipboardText: String = "") -> String {
        let now = Date()
        let dateFmt = DateFormatter()
        dateFmt.dateFormat = "yyyy-MM-dd"
        let timeFmt = DateFormatter()
        timeFmt.dateFormat = "HH:mm:ss"
        let dtFmt = DateFormatter()
        dtFmt.dateFormat = "yyyy-MM-dd HH:mm:ss"

        return content
            .replacingOccurrences(of: "{date}", with: dateFmt.string(from: now))
            .replacingOccurrences(of: "{time}", with: timeFmt.string(from: now))
            .replacingOccurrences(of: "{datetime}", with: dtFmt.string(from: now))
            .replacingOccurrences(of: "{uuid}", with: UUID().uuidString.lowercased())
            .replacingOccurrences(of: "{timestamp}", with: "\(Int64(now.timeIntervalSince1970))")
            .replacingOccurrences(of: "{timestamp_ms}", with: "\(Int64(now.timeIntervalSince1970 * 1000))")
            .replacingOccurrences(of: "{clipboard}", with: clipboardText)
    }
}

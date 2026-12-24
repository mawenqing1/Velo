import Foundation

public struct YoudaoDictionaryCandidate: Equatable {
    public let value: String
    public let note: String?

    public init(value: String, note: String?) {
        self.value = value
        self.note = note
    }
}

public struct YoudaoDictionaryEnrichment: Equatable {
    public let phonetic: String?
    public let candidates: [YoudaoDictionaryCandidate]
    public let definitions: [String]

    public var isEmpty: Bool {
        phonetic == nil && candidates.isEmpty && definitions.isEmpty
    }

    public init(phonetic: String?, candidates: [YoudaoDictionaryCandidate], definitions: [String]) {
        self.phonetic = phonetic
        self.candidates = candidates
        self.definitions = definitions
    }
}

/// 通过有道词典公开接口补充多候选翻译、释义与音标
public enum YoudaoDictionaryService {
    private static let cacheLock = NSLock()
    private static var cache: [String: YoudaoDictionaryEnrichment] = [:]
    private static var cacheOrder: [String] = []
    private static var failedAt: [String: Date] = [:]
    private static var inFlight: [String: [(YoudaoDictionaryEnrichment?) -> Void]] = [:]
    private static let maxCacheCount = 200

    public static func isYoudaoWorkflow(_ wf: WorkflowItem) -> Bool {
        let bundle = wf.bundleId.lowercased()
        if !bundle.isEmpty {
            return bundle.contains("youdao")
        }
        return wf.name.contains("有道") || wf.name.lowercased().contains("youdao")
    }

    public static func fetch(query: String, completion: @escaping (YoudaoDictionaryEnrichment?) -> Void) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            completion(nil)
            return
        }
        cacheLock.lock()
        if let cached = cache[trimmed] {
            cacheLock.unlock()
            completion(cached)
            return
        }
        if let failed = failedAt[trimmed], Date().timeIntervalSince(failed) < 5 {
            cacheLock.unlock()
            completion(nil)
            return
        }
        if inFlight[trimmed] != nil {
            inFlight[trimmed]?.append(completion)
            cacheLock.unlock()
            return
        }
        inFlight[trimmed] = [completion]
        cacheLock.unlock()

        var components = URLComponents(string: "https://dict.youdao.com/jsonapi")
        components?.queryItems = [URLQueryItem(name: "q", value: trimmed)]
        guard let url = components?.url else {
            finish(trimmed, result: nil)
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        request.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: request) { data, response, error in
            guard error == nil,
                  let data, !data.isEmpty,
                  let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode) else {
                DispatchQueue.main.async { finish(trimmed, result: nil) }
                return
            }
            let parsed = parse(data: data, query: trimmed)
            DispatchQueue.main.async { finish(trimmed, result: parsed) }
        }.resume()
    }

    private static func finish(_ query: String, result: YoudaoDictionaryEnrichment?) {
        cacheLock.lock()
        let callbacks = inFlight.removeValue(forKey: query) ?? []
        if let result {
            if cache[query] == nil {
                cacheOrder.append(query)
            }
            cache[query] = result
            failedAt.removeValue(forKey: query)
            while cacheOrder.count > maxCacheCount {
                let evicted = cacheOrder.removeFirst()
                cache.removeValue(forKey: evicted)
            }
        } else {
            failedAt[query] = Date()
            while failedAt.count > maxCacheCount {
                failedAt.removeValue(forKey: failedAt.keys.first ?? "")
            }
        }
        cacheLock.unlock()
        for callback in callbacks {
            callback(result)
        }
    }

    public static func parse(data: Data, query: String) -> YoudaoDictionaryEnrichment? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }

        let phonetic = extractPhonetic(root)
        var candidateList: [(value: String, note: String?)] = []
        var candidateIndex: [String: Int] = [:]

        func addCandidate(_ rawValue: String, note: String?) {
            let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { return }
            let key = value.lowercased()
            if let idx = candidateIndex[key] {
                if candidateList[idx].note == nil, let note, !note.isEmpty {
                    candidateList[idx].note = note
                }
            } else {
                candidateIndex[key] = candidateList.count
                candidateList.append((value, note?.isEmpty == true ? nil : note))
            }
        }

        // web_trans：同词条下的多个候选翻译
        if let webTrans = root["web_trans"] as? [String: Any],
           let entries = webTrans["web-translation"] as? [[String: Any]] {
            let lowerQuery = query.lowercased()
            let normalizedQuery = normalize(query)
            let chosen = entries.first(where: { (($0["key"] as? String)?.lowercased() ?? "") == lowerQuery })
                ?? entries.first(where: { normalize($0["key"] as? String ?? "") == normalizedQuery })
                ?? entries.first
            if let chosen, let trans = chosen["trans"] as? [[String: Any]] {
                for item in trans {
                    if let value = item["value"] as? String {
                        addCandidate(value, note: nil)
                    }
                }
            }
        }

        // ce：中文词条的英文释义候选
        if let ce = root["ce"] as? [String: Any],
           let ceWords = ce["word"] as? [[String: Any]] {
            for ceWord in ceWords {
                guard let trs = ceWord["trs"] as? [[String: Any]] else { continue }
                for group in trs {
                    guard let trList = group["tr"] as? [[String: Any]] else { continue }
                    for tr in trList {
                        guard let l = tr["l"] as? [String: Any] else { continue }
                        var term: String?
                        if let arr = l["i"] as? [Any] {
                            for entry in arr {
                                if let text = stringValue(entry), !text.isEmpty {
                                    term = text
                                    break
                                }
                            }
                        } else if let text = stringValue(l["i"]), !text.isEmpty {
                            term = text
                        }
                        guard let term else { continue }
                        let pos = (l["pos"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        let tran = (l["#tran"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        let note = [pos, tran].filter { !$0.isEmpty }.joined(separator: " ")
                        addCandidate(term, note: note.isEmpty ? nil : note)
                    }
                }
            }
        }

        // ec：英文词条的词典释义
        var definitions: [String] = []
        if let ec = root["ec"] as? [String: Any],
           let ecWords = ec["word"] as? [[String: Any]] {
            for ecWord in ecWords {
                guard let trs = ecWord["trs"] as? [[String: Any]] else { continue }
                for group in trs {
                    guard let trList = group["tr"] as? [[String: Any]] else { continue }
                    for tr in trList {
                        guard let l = tr["l"] as? [String: Any] else { continue }
                        let texts = extractStrings(l["i"])
                        let joined = texts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                        if !joined.isEmpty, !definitions.contains(joined) {
                            definitions.append(joined)
                        }
                    }
                }
            }
        }

        let enrichment = YoudaoDictionaryEnrichment(
            phonetic: phonetic,
            candidates: candidateList.map { YoudaoDictionaryCandidate(value: $0.value, note: $0.note) },
            definitions: definitions
        )
        return enrichment.isEmpty ? nil : enrichment
    }

    private static func extractPhonetic(_ root: [String: Any]) -> String? {
        func format(us: String?, uk: String?, phone: String?) -> String? {
            let us = us?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let uk = uk?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let phone = phone?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !us.isEmpty, !uk.isEmpty {
                return us == uk ? "/\(us)/" : "美 /\(us)/ · 英 /\(uk)/"
            }
            if !us.isEmpty { return "美 /\(us)/" }
            if !uk.isEmpty { return "英 /\(uk)/" }
            if !phone.isEmpty { return "拼音 \(phone)" }
            return nil
        }

        if let simple = root["simple"] as? [String: Any],
           let words = simple["word"] as? [[String: Any]],
           let first = words.first,
           let formatted = format(
               us: first["usphone"] as? String,
               uk: first["ukphone"] as? String,
               phone: first["phone"] as? String
           ) {
            return formatted
        }
        if let ec = root["ec"] as? [String: Any],
           let words = ec["word"] as? [[String: Any]],
           let first = words.first,
           let formatted = format(
               us: first["usphone"] as? String,
               uk: first["ukphone"] as? String,
               phone: first["phone"] as? String
           ) {
            return formatted
        }
        return nil
    }

    private static func stringValue(_ value: Any?) -> String? {
        if let text = value as? String {
            return text
        }
        if let dict = value as? [String: Any] {
            if let text = dict["#text"] as? String { return text }
            if let text = dict["l"] as? String { return text }
        }
        return nil
    }

    private static func extractStrings(_ value: Any?) -> [String] {
        if let text = stringValue(value) {
            return text.isEmpty ? [] : [text]
        }
        if let array = value as? [Any] {
            return array.flatMap { extractStrings($0) }
        }
        return []
    }

    private static func normalize(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }
}

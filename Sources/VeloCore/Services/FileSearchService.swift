import Foundation

/// 文件搜索条目
public struct FileEntry: Identifiable, Hashable {
    public var id: String { path }
    public let name: String
    public let path: String
    public let isDirectory: Bool
}

/// 基于 mdfind 的文件检索与本地目录浏览服务
public enum FileSearchService {
    /// 直接浏览以 / 或 ~ 开头的路径
    public static func browse(path rawPath: String, limit: Int = 40) -> [FileEntry] {
        let expanded = (rawPath as NSString).expandingTildeInPath
        let fm = FileManager.default
        var isDir: ObjCBool = false

        let searchDir: String
        let prefix: String
        if rawPath.hasSuffix("/") || (fm.fileExists(atPath: expanded, isDirectory: &isDir) && isDir.boolValue) {
            searchDir = expanded
            prefix = ""
        } else {
            searchDir = (expanded as NSString).deletingLastPathComponent
            prefix = (expanded as NSString).lastPathComponent.lowercased()
        }

        guard let items = try? fm.contentsOfDirectory(atPath: searchDir) else { return [] }
        let showHidden = prefix.hasPrefix(".")

        var results: [FileEntry] = []
        for item in items {
            if !showHidden && item.hasPrefix(".") { continue }
            if !prefix.isEmpty && !item.lowercased().contains(prefix) { continue }
            let full = (searchDir as NSString).appendingPathComponent(item)
            var entryIsDir: ObjCBool = false
            fm.fileExists(atPath: full, isDirectory: &entryIsDir)
            results.append(FileEntry(name: item, path: full, isDirectory: entryIsDir.boolValue))
        }

        return results.sorted { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }.prefix(limit).map { $0 }
    }

    /// 使用 macOS Spotlight (mdfind) 按文件名搜索，支持增量读取、超时强杀与取消
    public static func search(
        query rawQuery: String,
        limit: Int = 25,
        isCancelled: (() -> Bool)? = nil
    ) -> [FileEntry] {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 2 else { return [] }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        proc.arguments = ["-name", query]
        proc.standardInput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        proc.standardOutput = pipe

        do {
            try proc.run()
        } catch {
            return []
        }

        let stateLock = NSLock()
        var exited = false
        let killItem = DispatchWorkItem {
            stateLock.lock()
            let alive = !exited && proc.isRunning
            stateLock.unlock()
            if alive {
                kill(proc.processIdentifier, SIGKILL)
            }
        }
        let timeoutItem = DispatchWorkItem {
            stateLock.lock()
            let alive = !exited && proc.isRunning
            stateLock.unlock()
            guard alive else { return }
            proc.terminate()
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5, execute: killItem)
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3, execute: timeoutItem)

        let fm = FileManager.default
        let handle = pipe.fileHandleForReading
        var results: [FileEntry] = []
        var remainder = Data()
        var totalRead = 0
        let maxReadBytes = 1_000_000
        let newline = UInt8(ascii: "\n")

        func processLine(_ lineData: Data) {
            guard results.count < limit, !lineData.isEmpty else { return }
            let path = String(decoding: lineData, as: UTF8.self)
            if path.contains("/Library/Caches/") || path.contains("/.git/") || path.contains("/node_modules/") {
                return
            }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: path, isDirectory: &isDir) else { return }
            results.append(FileEntry(
                name: (path as NSString).lastPathComponent,
                path: path,
                isDirectory: isDir.boolValue
            ))
        }

        while results.count < limit && totalRead < maxReadBytes {
            if isCancelled?() == true { break }
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            totalRead += chunk.count
            remainder.append(chunk)
            while let idx = remainder.firstIndex(of: newline) {
                let line = remainder[remainder.startIndex..<idx]
                processLine(Data(line))
                remainder.removeSubrange(remainder.startIndex...idx)
                if results.count >= limit { break }
            }
        }
        if results.count < limit && !remainder.isEmpty && isCancelled?() != true {
            processLine(remainder)
        }

        if proc.isRunning {
            proc.terminate()
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.4, execute: killItem)
        }
        proc.waitUntilExit()
        stateLock.lock()
        exited = true
        stateLock.unlock()
        timeoutItem.cancel()
        killItem.cancel()

        return isCancelled?() == true ? [] : results
    }

    private static let metadataLock = NSLock()
    private static var metadataCache: [String: (Date, [(String, String)])] = [:]
    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"
        df.locale = Locale(identifier: "en_US_POSIX")
        return df
    }()

    /// 获取文件基础元信息，用于右侧预览栏展示（短时缓存避免 body 重复 IO）
    public static func fileMetadata(at path: String) -> [(String, String)] {
        metadataLock.lock()
        if let cached = metadataCache[path], Date().timeIntervalSince(cached.0) < 5 {
            metadataLock.unlock()
            return cached.1
        }
        metadataLock.unlock()

        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: path) else { return [] }
        var lines: [(String, String)] = [("路径", path)]
        if let size = attrs[.size] as? Int64 {
            let formatted = ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
            lines.append(("大小", formatted))
        }
        metadataLock.lock()
        if let mod = attrs[.modificationDate] as? Date {
            lines.append(("修改时间", dateFormatter.string(from: mod)))
        }
        if let type = attrs[.type] as? FileAttributeType {
            lines.append(("类型", type == .typeDirectory ? "文件夹" : "文件"))
        }
        metadataCache[path] = (Date(), lines)
        if metadataCache.count > 200 {
            metadataCache.removeAll()
        }
        metadataLock.unlock()
        return lines
    }
}

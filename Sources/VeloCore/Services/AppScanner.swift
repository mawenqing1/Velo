import Foundation

/// 已索引的 macOS 应用条目
public struct IndexedApp: Identifiable, Hashable {
    public var id: String { path }
    public let name: String
    public let localizedName: String
    public let path: String
    public let bundleId: String
    public let aliases: [String]
}

/// 扫描并缓存本机安装的所有 .app 应用
public final class AppScanner {
    private let queue = DispatchQueue(label: "com.velo.appscanner", qos: .userInitiated)
    private var cachedApps: [IndexedApp] = []
    private let lock = NSLock()

    public init() {}

    public var apps: [IndexedApp] {
        lock.lock()
        defer { lock.unlock() }
        return cachedApps
    }

    public func refresh(completion: (([IndexedApp]) -> Void)? = nil) {
        queue.async { [weak self] in
            let scanned = Self.scanAllApps()
            self?.lock.lock()
            self?.cachedApps = scanned
            self?.lock.unlock()
            DispatchQueue.main.async {
                completion?(scanned)
            }
        }
    }

    public static func scanAllApps() -> [IndexedApp] {
        let fm = FileManager.default
        let home = NSHomeDirectory()
        let roots: [(path: String, maxDepth: Int)] = [
            ("/Applications", 2),
            ("/System/Applications", 2),
            ("\(home)/Applications", 2),
            ("/System/Library/CoreServices/Applications", 1),
            ("/System/Library/CoreServices", 0)
        ]

        var seenPaths = Set<String>()
        var results: [IndexedApp] = []

        func collect(dir: String, depth: Int) {
            guard let items = try? fm.contentsOfDirectory(atPath: dir) else { return }
            for item in items {
                let fullPath = (dir as NSString).appendingPathComponent(item)
                if item.hasSuffix(".app") {
                    guard !seenPaths.contains(fullPath) else { continue }
                    seenPaths.insert(fullPath)
                    let baseName = (item as NSString).deletingPathExtension
                    let bundle = Bundle(path: fullPath)
                    let bundleId = bundle?.bundleIdentifier ?? ""
                    let displayName = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                        ?? (bundle?.localizedInfoDictionary?["CFBundleDisplayName"] as? String)
                        ?? (bundle?.localizedInfoDictionary?["CFBundleName"] as? String)
                        ?? fm.displayName(atPath: fullPath).replacingOccurrences(of: ".app", with: "")
                    let finalLocalized = displayName.isEmpty ? baseName : displayName

                    var aliasSet = Set<String>()
                    aliasSet.insert(baseName)
                    aliasSet.insert(finalLocalized)
                    let pf1 = FuzzyMatcher.pinyinForms(for: finalLocalized)
                    let pf2 = FuzzyMatcher.pinyinForms(for: baseName)
                    aliasSet.insert(pf1.full)
                    aliasSet.insert(pf1.initials)
                    aliasSet.insert(pf2.full)
                    aliasSet.insert(pf2.initials)
                    if let last = bundleId.split(separator: ".").last {
                        aliasSet.insert(String(last))
                    }
                    results.append(IndexedApp(
                        name: baseName,
                        localizedName: finalLocalized,
                        path: fullPath,
                        bundleId: bundleId,
                        aliases: Array(aliasSet).filter { !$0.isEmpty }
                    ))
                } else if depth > 0 {
                    var isDir: ObjCBool = false
                    if fm.fileExists(atPath: fullPath, isDirectory: &isDir), isDir.boolValue {
                        collect(dir: fullPath, depth: depth - 1)
                    }
                }
            }
        }

        for root in roots {
            if root.maxDepth == 0 {
                // 只取 CoreServices 顶层常见工具 Finder
                let finder = "/System/Library/CoreServices/Finder.app"
                if fm.fileExists(atPath: finder) && !seenPaths.contains(finder) {
                    seenPaths.insert(finder)
                    results.append(IndexedApp(
                        name: "Finder",
                        localizedName: "访达",
                        path: finder,
                        bundleId: "com.apple.finder",
                        aliases: ["Finder", "访达", "fangda", "fd"]
                    ))
                }
            } else {
                collect(dir: root.path, depth: root.maxDepth)
            }
        }

        return results.sorted { $0.localizedName.localizedCaseInsensitiveCompare($1.localizedName) == .orderedAscending }
    }
}

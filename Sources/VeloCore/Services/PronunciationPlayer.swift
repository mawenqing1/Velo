import Foundation
import AVFoundation

/// 基于有道 dictvoice 接口的读音播放器（主线程串行安全、支持英/美音与总字节 LRU 上限）
public final class PronunciationPlayer {
    public static let shared = PronunciationPlayer()

    private var player: AVAudioPlayer?
    private var task: URLSessionDataTask?
    private var cache: [String: Data] = [:]
    private var cacheOrder: [String] = []
    private var totalCacheBytes = 0
    private var requestID = 0
    private let maxCacheCount = 100
    private let maxSingleAudioBytes = 2 * 1024 * 1024
    private let maxTotalCacheBytes = 20 * 1024 * 1024
    private let maxTextLength = 120

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 6
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    private init() {}

    /// accent: 1=英音, 2=美音
    public func speak(_ text: String, accent: Int = 1, completion: ((Bool) -> Void)? = nil) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in
                self?.speak(text, accent: accent, completion: completion)
            }
            return
        }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxTextLength else {
            completion?(false)
            return
        }
        let voiceType = accent == 2 ? 2 : 1
        let cacheKey = "\(voiceType):\(trimmed.lowercased())"

        requestID += 1
        let currentID = requestID
        task?.cancel()
        task = nil

        if let cached = cache[cacheKey] {
            touchLRU(cacheKey)
            play(cached, requestID: currentID, completion: completion)
            return
        }

        var components = URLComponents(string: "https://dict.youdao.com/dictvoice")
        components?.queryItems = [
            URLQueryItem(name: "audio", value: trimmed),
            URLQueryItem(name: "type", value: "\(voiceType)")
        ]
        guard let url = components?.url else {
            completion?(false)
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 6
        request.cachePolicy = .reloadIgnoringLocalCacheData
        task = session.dataTask(with: request) { [weak self] data, response, error in
            DispatchQueue.main.async {
                guard let self, self.requestID == currentID else { return }
                if let urlError = error as? URLError, urlError.code == .cancelled {
                    return
                }
                guard error == nil,
                      let data, !data.isEmpty, data.count <= self.maxSingleAudioBytes,
                      let http = response as? HTTPURLResponse,
                      (200..<300).contains(http.statusCode) else {
                    completion?(false)
                    return
                }
                guard let audioPlayer = try? AVAudioPlayer(data: data) else {
                    completion?(false)
                    return
                }
                self.storeCache(data, forKey: cacheKey)
                self.play(audioPlayer, requestID: currentID, completion: completion)
            }
        }
        task?.resume()
    }

    private func touchLRU(_ key: String) {
        if let idx = cacheOrder.firstIndex(of: key) {
            cacheOrder.remove(at: idx)
        }
        cacheOrder.append(key)
    }

    private func storeCache(_ data: Data, forKey key: String) {
        if let old = cache[key] {
            totalCacheBytes -= old.count
        }
        cache[key] = data
        totalCacheBytes += data.count
        touchLRU(key)
        while cacheOrder.count > maxCacheCount || totalCacheBytes > maxTotalCacheBytes {
            guard let evictedKey = cacheOrder.first else { break }
            cacheOrder.removeFirst()
            if let removed = cache.removeValue(forKey: evictedKey) {
                totalCacheBytes -= removed.count
            }
        }
    }

    private func play(_ data: Data, requestID id: Int, completion: ((Bool) -> Void)?) {
        guard id == requestID else { return }
        guard let audioPlayer = try? AVAudioPlayer(data: data) else {
            completion?(false)
            return
        }
        play(audioPlayer, requestID: id, completion: completion)
    }

    private func play(_ audioPlayer: AVAudioPlayer, requestID id: Int, completion: ((Bool) -> Void)?) {
        guard id == requestID else { return }
        player?.stop()
        player = audioPlayer
        audioPlayer.prepareToPlay()
        let playing = audioPlayer.play()
        completion?(playing)
    }
}

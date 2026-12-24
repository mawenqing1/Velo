import Foundation
import AVFoundation

/// 基于有道 dictvoice 接口的读音播放器
public final class PronunciationPlayer {
    public static let shared = PronunciationPlayer()

    private var player: AVAudioPlayer?
    private var task: URLSessionDataTask?
    private var cache: [String: Data] = [:]
    private var cacheOrder: [String] = []
    private var requestID = 0
    private let maxCacheCount = 100
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 6
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    private init() {}

    public func speak(_ text: String, completion: ((Bool) -> Void)? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            completion?(false)
            return
        }
        requestID += 1
        let currentID = requestID
        task?.cancel()
        task = nil

        if let cached = cache[trimmed] {
            play(cached, requestID: currentID, completion: completion)
            return
        }

        var components = URLComponents(string: "https://dict.youdao.com/dictvoice")
        components?.queryItems = [
            URLQueryItem(name: "audio", value: trimmed),
            URLQueryItem(name: "type", value: "1")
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
                      let data, !data.isEmpty,
                      let http = response as? HTTPURLResponse,
                      (200..<300).contains(http.statusCode) else {
                    completion?(false)
                    return
                }
                guard let audioPlayer = try? AVAudioPlayer(data: data) else {
                    completion?(false)
                    return
                }
                self.cache[trimmed] = data
                self.cacheOrder.append(trimmed)
                while self.cacheOrder.count > self.maxCacheCount {
                    let evicted = self.cacheOrder.removeFirst()
                    self.cache.removeValue(forKey: evicted)
                }
                self.play(audioPlayer, requestID: currentID, completion: completion)
            }
        }
        task?.resume()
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

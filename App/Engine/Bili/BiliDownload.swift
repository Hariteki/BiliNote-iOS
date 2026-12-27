import Foundation

struct BiliDownload: Sendable {
    typealias Progress = @Sendable (Double) -> Void
    typealias Transfer = @Sendable (URLRequest, URL, @escaping Progress) async throws -> Void
    private let api: BiliApi
    private let transfer: Transfer

    init(api: BiliApi = .shared, transfer: @escaping Transfer = MediaTransfers.download) {
        self.api = api
        self.transfer = transfer
    }

    static func quality(seconds: Int) -> Int { seconds > 1800 ? 16 : seconds > 600 ? 32 : 64 }

    static func audioSources(_ data: PlayurlData) throws -> [String] {
        guard let dash = data.dash else { throw BiliError.api(code: nil, message: "该视频没有 DASH 音频流") }
        func score(_ stream: DashStream) -> Int64 {
            let bonus: Int64 = stream.codecs?.hasPrefix("mp4a") == true ? 10_000_000 : 0
            return max(0, min(stream.bandwidth ?? 0, .max - bonus)) + bonus
        }
        guard let best = dash.audio?.max(by: { score($0) < score($1) }) else { throw BiliError.noAudio }
        return [best.baseUrl ?? ""] + (best.backupUrl ?? [])
    }

    func downloadAudio(_ info: VideoInfo, to target: URL, progress: @escaping Progress = { _ in }) async throws {
        let play = try await api.fetchPlayurl(info, fnval: 16, qn: 64)
        try await fetch(try Self.audioSources(play), referer: info.webpageUrl, to: target, progress: progress)
    }

    func downloadVideo(_ info: VideoInfo, to target: URL, qn: Int? = nil,
                       progress: @escaping Progress = { _ in }) async throws {
        let play = try await api.fetchPlayurl(info, fnval: 1, qn: qn ?? Self.quality(seconds: info.duration))
        guard let segments = play.durl, !segments.isEmpty else { throw BiliError.noVideoStream }
        var parts = [URL]()
        for (index, segment) in segments.enumerated() {
            let part = segments.count == 1 ? target :
                target.deletingLastPathComponent().appending(path: "parts/part-\(index).mp4")
            if segments.count == 1 || !FileManager.default.fileExists(atPath: part.path) {
                try await fetch([segment.url ?? ""] + (segment.backupUrl ?? []), referer: info.webpageUrl, to: part) {
                    progress((Double(index) + $0) / Double(segments.count))
                }
            }
            parts.append(part)
        }
        if parts.count > 1 {
            try await MediaKit.mergeVideos(parts, to: target)
            for part in parts { try? FileManager.default.removeItem(at: part) }
        }
    }

    func fetch(_ urls: [String], referer: String, to target: URL, progress: @escaping Progress) async throws {
        var lastError: Error = BiliError.network("没有有效的下载地址")
        for address in urls {
            try Task.checkCancellation()
            guard let url = URL(string: Util.httpsUrl(address)), url.scheme == "https", url.host != nil else { continue }
            var request = URLRequest(url: url)
            request.allHTTPHeaderFields = BiliApi.headers(referer: referer)
            request.setValue("*/*", forHTTPHeaderField: "Accept")
            request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            do {
                try await transfer(request, target, progress)
                try Task.checkCancellation()
                return
            } catch {
                try Task.checkCancellation()
                lastError = error
            }
        }
        throw lastError
    }
}

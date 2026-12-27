import AVFoundation
import Foundation

/// 云转写的会话与 B 站登录会话隔离。测试可以逐次检查上传数据，无需真实 Key。
struct ASRHTTP: Sendable {
    struct Reply: Sendable {
        let status: Int
        var data = Data()
        var etag: String?
        var ok: Bool { (200..<300).contains(status) }
        var detail: String {
            struct Failure: Decodable {
                struct Reason: Decodable { var message: String? }
                var message: String?
                var msg: String?
                var error: Reason?
            }
            let info = try? JSONDecoder().decode(Failure.self, from: data)
            let message = info?.error?.message ?? info?.message ?? info?.msg ?? ""
            return message.isEmpty ? "HTTP \(status)" : String(message.prefix(200))
        }
    }

    let send: @Sendable (URLRequest) async throws -> Reply
    static let live: Self = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        let session = URLSession(configuration: config)
        return Self { request in
            try Task.checkCancellation()
            let (data, response) = try await session.data(for: request)
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse else { throw ASRError("云转写服务未返回有效响应") }
            return Reply(status: http.statusCode, data: data, etag: http.value(forHTTPHeaderField: "ETag"))
        }
    }()
}

extension ASRAudio {
    /// 若上游误传视频或双音轨文件，先单独导出音频，绝不将整个视频提交给转写服务。
    func uploadAudio<T>(_ use: (ASRAudio) async throws -> T) async throws -> T {
        let ext = asset.url.pathExtension.lowercased()
        if ["m4a", "wav", "mp3"].contains(ext), try await asset.load(.tracks).count == 1 {
            return try await use(self)
        }
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString).appendingPathExtension("m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        try await MediaKit.extractAudio(from: asset.url, to: url)
        return try await use(try await ASRAudio(url))
    }
}

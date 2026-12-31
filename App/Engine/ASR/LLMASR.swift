import AVFoundation
import Foundation

struct LLMASR: Sendable {
    enum Provider { case openAI, groq }
    let provider: Provider
    private let apiKey: String
    private let baseURL: URL?
    private let http: ASRHTTP

    init(provider: Provider, apiKey: String, baseURL: URL? = nil, http: ASRHTTP = .live) {
        self.provider = provider
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.baseURL = baseURL
        self.http = http
    }

    func transcribe(_ audio: URL, progress: @Sendable (Double) -> Void = { _ in }) async throws -> Transcript {
        let name = provider == .groq ? "Groq" : "OpenAI"
        guard !apiKey.isEmpty else { throw ASRError("请先配置 \(name) 语音转写 API Key") }
        let standard = provider == .groq ? "https://api.groq.com/openai/v1" : "https://api.openai.com/v1"
        guard let base = baseURL ?? URL(string: standard), let scheme = base.scheme, ["https", "http"].contains(scheme),
              base.host != nil, base.user == nil, base.password == nil else { throw ASRError("转写服务地址无效") }
        let endpoint = base.appending(path: "audio/transcriptions")
        let input = try await ASRAudio(audio)
        return try await input.uploadAudio { audio in
            var output: [Transcript.Segment] = []
            var language: String?
            var source = ""
            var selected: Format?
            progress(0)
            // 两家采用相同的保守上限，为 multipart 边界留余量。
            try await audio.chunks(limit: 24_000_000) { file, start, duration in
                let (part, format) = try await upload(file, duration, endpoint, selected: selected)
                selected = format
                if language == nil && !part.segments.isEmpty { language = part.language }
                source = part.raw.source
                for line in part.segments {
                    output.append(.init(start: start + line.start, end: start + line.end, text: line.text))
                }
                progress(min(1, (start + duration) / audio.duration))
            }
            return .recognized(output, language: language, source: source)
        }
    }

    private struct Format {
        let model: String
        let verbose: Bool
    }

    private func upload(_ file: URL, _ duration: Double, _ endpoint: URL,
                        selected: Format?) async throws -> (Transcript, Format) {
        let formats: [Format]
        if let selected {
            formats = [selected]
        } else if provider == .groq {
            formats = [.init(model: "whisper-large-v3-turbo", verbose: true)]
        } else {
            // 官方 gpt-transcribe 仅支持 JSON，兼容服务仍可先尝试获取时间戳。
            let official = endpoint.host?.lowercased() == "api.openai.com"
            let verbose = Format(model: "gpt-transcribe", verbose: true)
            formats = (official ? [] : [verbose]) + [
                Format(model: "gpt-transcribe", verbose: false),
                Format(model: "whisper-1", verbose: true),
                Format(model: "whisper-1", verbose: false)
            ]
        }
        let bytes = try Data(contentsOf: file, options: .mappedIfSafe)
        var failure = "转写接口无响应"
        for format in formats {
            try Task.checkCancellation()
            let boundary = "BiliNote-" + UUID().uuidString
            var request = URLRequest(url: endpoint, timeoutInterval: 300)
            request.httpMethod = "POST"
            request.setValue("Bearer " + apiKey, forHTTPHeaderField: "Authorization")
            request.setValue("multipart/form-data; boundary=" + boundary, forHTTPHeaderField: "Content-Type")
            request.httpBody = Self.multipart(bytes, ext: file.pathExtension.lowercased(), boundary: boundary, format: format)
            let reply = try await http.send(request)
            try Task.checkCancellation()
            if reply.ok {
                let source = provider == .groq ? "groq" : "openai:" + format.model
                return (try Self.parse(reply.data, duration: duration, source: source), format)
            }
            failure = reply.detail.replacingOccurrences(of: apiKey, with: "••••")
            // 只在模型或返回格式不兼容时尝试其他组合，认证和限流错误直接交回。
            if ![400, 404, 422].contains(reply.status) { break }
        }
        throw ASRError((provider == .groq ? "Groq" : "OpenAI") + " 转写失败：" + failure)
    }

    private static func multipart(_ file: Data, ext: String, boundary: String, format: Format) -> Data {
        var body = Data()
        func append(_ value: String) { body.append(contentsOf: value.utf8) }
        func field(_ name: String, _ value: String) {
            append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n")
        }
        field("model", format.model)
        if format.verbose { field("response_format", "verbose_json") }
        let mime = ext == "wav" ? "audio/wav" : (ext == "mp3" ? "audio/mpeg" : "audio/mp4")
        append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"audio.\(ext)\"\r\n")
        append("Content-Type: \(mime)\r\n\r\n")
        body.append(file)
        append("\r\n--\(boundary)--\r\n")
        return body
    }

    static func parse(_ data: Data, duration: Double, source: String) throws -> Transcript {
        struct Response: Decodable {
            struct Language: Decodable { let code: String? }
            struct Line: Decodable { let start: Double?; let end: Double?; let text: String? }
            let language: String?
            let languages: [Language]?
            let segments: [Line]?
            let text: String?
            let duration: Double?
        }
        guard !data.isEmpty else { throw ASRError("转写接口未返回数据") }
        let response = try BiliJSON.decode(Response.self, from: data)
        guard response.segments != nil || response.text != nil else { throw ASRError("转写结果格式不正确") }
        var segments: [Transcript.Segment] = (response.segments ?? []).compactMap { line in
            let text = line.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !text.isEmpty else { return nil }
            let start = min(duration, max(0, line.start ?? 0))
            let end = min(duration, max(start, line.end ?? duration))
            return .init(start: start, end: end, text: text)
        }
        if segments.isEmpty, let text = response.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            let reported = response.duration ?? 0
            segments.append(.init(start: 0, end: reported > 0 ? min(reported, duration) : duration, text: text))
        }
        let code = response.languages?.first?.code
        return .recognized(segments, language: code?.isEmpty == false ? code : response.language, source: source)
    }
}

extension ASRAudio {
    /// 按时间轴切成独立可解码的 M4A，逐片上传和清理，避免字节截断破坏容器。
    /// 每片经 AVMutableComposition 把目标区间平移到零点（时间戳连续），再走 PCM→AAC 转码。
    func chunks(limit: Int, consume: (URL, Double, Double) async throws -> Void) async throws {
        if bytes <= limit {
            try await consume(asset.url, 0, duration)
            return
        }
        let range = try await track.load(.timeRange)
        var start: Double = 0
        var window = min(duration, Double(limit) / 32_000)
        while start < duration {
            try Task.checkCancellation()
            let url = URL.temporaryDirectory.appending(path: UUID().uuidString).appendingPathExtension("m4a")
            defer { try? FileManager.default.removeItem(at: url) }
            let length = min(duration - start, window)
            let piece = AVMutableComposition()
            guard let audio = piece.addMutableTrack(withMediaType: .audio,
                                                    preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw MediaKitError.cannotExport
            }
            let offset = CMTime(seconds: start, preferredTimescale: 48_000)
            try audio.insertTimeRange(CMTimeRange(start: range.start + offset,
                                                  duration: CMTime(seconds: length, preferredTimescale: 48_000)),
                                      of: track, at: .zero)
            try await MediaTranscoder.transcodeToAAC(asset: piece, audio: audio, to: url)
            let chunk = try await ASRAudio(url)
            // 允许 AAC 编码的帧边界误差，拒绝以原计划时长跳过未导出的语音。
            guard abs(chunk.duration - length) <= 0.15 else {
                throw ASRError("音频分片时长不完整，请重试")
            }
            if chunk.bytes > limit {
                guard length > 1 else { throw ASRError("音频分片仍超出上传大小限制") }
                window = length / 2
                continue
            }
            try await consume(url, start, length)
            start += length
        }
    }
}

import Foundation

struct BCutASR: Sendable {
    var http = ASRHTTP.live
    private static let base = "https://member.bilibili.com/x/bcut/rubick-interface"

    func transcribe(_ audio: URL, progress: @Sendable (Double) -> Void = { _ in }) async throws -> Transcript {
        let input = try await ASRAudio(audio)
        return try await input.uploadAudio { audio in
            try Task.checkCancellation()
            progress(0)
            let upload: Upload = try await call("/resource/create", "创建上传", body: [
                "type": 2, "name": "audio.mp3", "size": audio.bytes, "ResourceFileType": "mp3", "model_id": "8"
            ])
            let etags = try await put(audio, upload, progress: progress)
            let file: Resource = try await call("/resource/create/complete", "提交上传", body: [
                "InBossKey": upload.inBossKey.value, "ResourceId": upload.resourceId.value,
                "Etags": etags.joined(separator: ","), "UploadId": upload.uploadId.value, "model_id": "8"
            ])
            guard !file.downloadUrl.isEmpty else { throw ASRError("必剪未返回音频地址") }
            let job: Job = try await call("/task", "创建转写任务", body: ["resource": file.downloadUrl, "model_id": "8"])
            guard !job.taskId.value.isEmpty else { throw ASRError("必剪未返回任务 ID") }
            progress(0.85)
            // 创建和查询的 model_id 在原协议中不同。
            let resultURL = "/task/result?model_id=7&task_id=" + FormEncode.javaEncode(job.taskId.value)
            for attempt in 0..<500 {
                try Task.checkCancellation()
                let state: State
                do {
                    state = try await call(resultURL, "查询转写任务")
                } catch let error as URLError where error.code != .cancelled && attempt < 499 {
                    try await Task.sleep(for: .seconds(1))
                    continue
                }
                switch state.state {
                case 4:
                    guard let text = state.result, !text.isEmpty else { throw ASRError("必剪转写结果为空") }
                    let output = try Self.parse(Data(text.utf8))
                    progress(1)
                    return output
                case 3:
                    throw ASRError("必剪转写失败：\(state.message ?? "任务失败")")
                default:
                    try await Task.sleep(for: .seconds(1))
                }
            }
            throw ASRError("必剪转写超时，请稍后重试")
        }
    }

    private func put(_ audio: ASRAudio, _ upload: Upload, progress: @Sendable (Double) -> Void) async throws -> [String] {
        let size = upload.perSize ?? 5 * 1024 * 1024
        guard size > 0, size <= 64 * 1024 * 1024, upload.uploadUrls.count > (audio.bytes - 1) / size else {
            throw ASRError("必剪未返回完整的分片信息")
        }
        let input = try FileHandle(forReadingFrom: audio.asset.url)
        defer { try? input.close() }
        var sent = 0
        var tags: [String] = []
        for address in upload.uploadUrls where sent < audio.bytes {
            try Task.checkCancellation()
            guard let url = URL(string: address), url.scheme == "https", url.host != nil else {
                throw ASRError("必剪返回的上传地址无效")
            }
            let length = min(size, audio.bytes - sent)
            guard let data = try input.read(upToCount: length), data.count == length else {
                throw ASRError("音频分片读取失败")
            }
            var request = URLRequest(url: url, timeoutInterval: 180)
            request.httpMethod = "PUT"
            request.httpBody = data
            request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            let result = try await http.send(request)
            guard result.ok else { throw ASRError("必剪上传分片失败：HTTP \(result.status)") }
            let tag = result.etag?.trimmingCharacters(in: CharacterSet(charactersIn: "\" \t\n")) ?? ""
            guard !tag.isEmpty else { throw ASRError("必剪上传分片未返回 ETag") }
            tags.append(tag)
            sent += length
            progress(0.8 * Double(sent) / Double(audio.bytes))
        }
        return tags
    }

    private func call<T: Decodable>(_ path: String, _ action: String, body: [String: Any]? = nil) async throws -> T {
        try Task.checkCancellation()
        guard let url = URL(string: Self.base + path) else { throw ASRError("必剪任务地址无效") }
        var request = URLRequest(url: url, timeoutInterval: body == nil ? 30 : 60)
        request.setValue("Bilibili/1.0.0 (https://www.bilibili.com)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let body {
            request.httpMethod = "POST"
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let result = try await http.send(request)
        guard result.ok else { throw ASRError("必剪\(action)失败：\(result.detail)") }
        guard !result.data.isEmpty else { throw ASRError("必剪\(action)未返回数据") }
        return try BiliJSON.decode(ApiEnvelope<T>.self, from: result.data).requireData("必剪" + action)
    }

    static func parse(_ data: Data) throws -> Transcript {
        struct Speech: Decodable {
            struct Sentence: Decodable {
                var transcript: String?
                var startTime: Double?
                var endTime: Double?
            }
            var language: String?
            var utterances: [Sentence]
        }
        let speech = try BiliJSON.decode(Speech.self, from: data)
        let segments: [Transcript.Segment] = speech.utterances.compactMap { line in
            let text = line.transcript?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !text.isEmpty else { return nil }
            let start = max(0, line.startTime ?? 0)
            return .init(start: start / 1000, end: max(start, line.endTime ?? 0) / 1000, text: text)
        }
        return .recognized(segments, language: speech.language, source: "bcut")
    }

    private struct ID: Decodable {
        let value: String
        init(from decoder: Decoder) throws {
            let item = try decoder.singleValueContainer()
            if let s = try? item.decode(String.self) { value = s }
            else { value = String(try item.decode(Int64.self)) }
        }
    }
    private struct Upload: Decodable {
        let inBossKey: ID
        let resourceId: ID
        let uploadId: ID
        let perSize: Int?
        let uploadUrls: [String]
    }
    private struct Resource: Decodable { let downloadUrl: String }
    private struct Job: Decodable { let taskId: ID }
    private struct State: Decodable {
        let state: Int
        let result: String?
        let message: String?
    }
}

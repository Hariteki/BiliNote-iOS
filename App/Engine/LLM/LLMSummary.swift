import CryptoKit
import Foundation

extension LLMClient {
    typealias Progress = @Sendable (Double, String) async -> Void

    /// 只保留图片路径。读图和 Base64 编码跟随当前分片，避免把整段长视频的截图加载到内存。
    private struct Chunk {
        var lines: [String] = []
        var bytes = 0
        var images: [URL] = []

        func message(_ kit: PromptKit) throws -> LLMMessage {
            let text = lines.isEmpty ? PromptKit.visionOnly : lines.joined(separator: "\n")
            let urls = try images.map { image in
                try Task.checkCancellation()
                return try jpegPrefix + Data(contentsOf: image).base64EncodedString()
            }
            return LLMMessage(text: kit.prompt(text), images: urls)
        }
    }

    private static let jpegPrefix = "data:image/jpeg;base64,"

    /// 对整个 JSON 请求计费，预留兼容接口补发 max_tokens 的空间。
    private func budget(_ text: String, _ count: Int = 0) throws -> Int {
        let message = LLMMessage(text: text, images: Array(repeating: Self.jpegPrefix, count: count))
        return try LLMRequest.json(LLMRequest(model: provider.model, messages: [message], max_tokens: 16384)).count
    }

    private func chunks(segments: [Transcript.Segment], images: [URL], kit: PromptKit,
                        progress: Progress) async throws -> [Chunk] {
        let base = try budget(kit.prompt(""))
        let capacity = maxRequestBytes - base
        guard capacity > 0 else { throw LLMError("笔记提示词超过单次请求上限，请缩短补充要求") }

        // JSON 字符串去掉两侧引号得到内容长度，换行符编码后占 2 字节。
        var result = [Chunk]()
        var batch = Chunk(bytes: base)
        for segment in segments {
            try Task.checkCancellation()
            let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { continue }
            let time = PromptKit.time(segment.start) + " - "
            let line = time + text
            let size = try LLMRequest.json(line).count - 2
            let separator = batch.lines.isEmpty ? 0 : 2
            if batch.bytes + separator + size <= maxRequestBytes {
                batch.lines.append(line)
                batch.bytes += separator + size
                continue
            }
            if !batch.lines.isEmpty { result.append(batch) }
            if size <= capacity {
                batch = Chunk(lines: [line], bytes: base + size)
                continue
            }
            // 长独白没有天然分段。按扩展字形簇二分，保留原时间，不拆开 emoji 或截断 UTF-8。
            let characters = Array(text)
            var start = 0
            while start < characters.count {
                try Task.checkCancellation()
                var lo = start + 1, hi = start + min(characters.count - start, capacity)
                var stop = start, bestSize = 0
                while lo <= hi {
                    let mid = (lo + hi) / 2
                    let candidate = try LLMRequest.json(time + String(characters[start..<mid])).count - 2
                    if candidate <= capacity {
                        stop = mid
                        bestSize = candidate
                        lo = mid + 1
                    } else {
                        hi = mid - 1
                    }
                }
                guard stop > start else { throw LLMError("单条转写内容无法放入单次请求") }
                batch = Chunk(lines: [time + String(characters[start..<stop])], bytes: base + bestSize)
                start = stop
                if start < characters.count { result.append(batch) }
            }
        }
        if !batch.lines.isEmpty { result.append(batch) }

        let textCount = result.count
        if !images.isEmpty {
            let first = try budget("", 1)
            let firstExtra = try first - budget("")
            let nextExtra = try budget("", 2) - first
            let visionBase = try budget(kit.prompt(PromptKit.visionOnly))
            var skipped = 0
            for (i, file) in images.enumerated() {
                try Task.checkCancellation()
                guard file.isFileURL,
                      let bytes = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes > 0,
                      bytes <= maxRequestBytes else { skipped += 1; continue }
                let encoded = (bytes + 2) / 3 * 4
                let preferred = i * textCount / images.count
                if let index = (preferred..<result.count).first(where: {
                    let chunk = result[$0]
                    let extra = chunk.images.isEmpty ? firstExtra : nextExtra
                    return chunk.images.count < provider.imageLimit && chunk.bytes + encoded + extra <= maxRequestBytes
                }) {
                    let extra = result[index].images.isEmpty ? firstExtra : nextExtra
                    result[index].images.append(file)
                    result[index].bytes += encoded + extra
                } else if visionBase + encoded + firstExtra <= maxRequestBytes {
                    result.append(Chunk(bytes: visionBase + encoded + firstExtra, images: [file]))
                } else {
                    skipped += 1
                }
            }
            if skipped > 0 {
                guard !result.isEmpty else { throw LLMError("画面拼图过大或无法读取，无法生成纯画面笔记") }
                await progress(0, "已跳过 \(skipped) 张过大或无法读取的画面拼图")
            }
        }
        guard !result.isEmpty else { throw LLMError("未找到可用于生成笔记的转写内容或画面") }
        return result
    }

    private struct Draft: Codable {
        let fingerprint: Data
        let text: String
    }

    /// 同一任务的分片按服务、模型、提示词及图片内容校验，恢复时只重跑变化或未完成的部分。
    private func draft(_ message: LLMMessage, directory: URL?, round: Int, index: Int) async throws -> String {
        try Task.checkCancellation()
        guard let directory else { return try await completion([message]) }
        let url = directory.appending(path: "draft-\(round)-\(index).json")
        // 旧版草稿没有校验结束原因，无法辨别是否截断。
        let key = try LLMRequest.json(["draft-v2", provider.baseURL, provider.type, provider.model])
        var hash = SHA256()
        hash.update(data: key)
        hash.update(data: try LLMRequest.json(message))
        let fingerprint = Data(hash.finalize())
        if let data = try? Data(contentsOf: url),
           let cached = try? JSONDecoder().decode(Draft.self, from: data),
           cached.fingerprint == fingerprint, !cached.text.isEmpty {
            return cached.text
        }
        let text = try await completion([message])
        let data = try JSONEncoder().encode(Draft(fingerprint: fingerprint, text: text))
        try data.write(to: url, options: .atomic)
        return text
    }

    func summarize(info: VideoInfo, transcript: Transcript?, images: [URL] = [],
                   options: PromptKit.Options = .init(), draftDirectory: URL? = nil,
                   progress: Progress = { _, _ in }) async throws -> String {
        try Task.checkCancellation()
        var segments = transcript?.segments ?? []
        if segments.allSatisfy({ $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
           let full = transcript?.fullText, !full.isEmpty {
            segments = [.init(start: 0, end: Double(info.duration), text: full)]
        }
        let kit = PromptKit(info: info, options: options)
        let batches = try await chunks(segments: segments, images: images, kit: kit, progress: progress)
        if let draftDirectory {
            try FileManager.default.createDirectory(at: draftDirectory, withIntermediateDirectories: true)
        }
        var partials = [String]()
        let fraction = batches.count == 1 ? 1.0 : 0.8
        for (index, chunk) in batches.enumerated() {
            try Task.checkCancellation()
            await progress(fraction * Double(index) / Double(batches.count), "正在生成笔记 \(index + 1)/\(batches.count)…")
            partials.append(try await draft(chunk.message(kit), directory: draftDirectory, round: 0, index: index))
        }

        // 每轮至少合并一组。若任何两份都放不下，保留全部原文，避免超预算或只返回第一份。
        var round = 0
        while partials.count > 1 && round < 10 {
            try Task.checkCancellation()
            var groups = [[String]]()
            var group = [String]()
            for part in partials {
                if !group.isEmpty, try budget(PromptKit.merge(group + [part])) > maxRequestBytes {
                    groups.append(group)
                    group = []
                }
                group.append(part)
            }
            if !group.isEmpty { groups.append(group) }
            if groups.count == partials.count { break }
            round += 1
            var merged = [String]()
            for (index, pieces) in groups.enumerated() {
                if pieces.count == 1 { merged.append(pieces[0]); continue }
                let remaining = pow(0.5, Double(round - 1)) * 0.2
                let value = 1 - remaining + remaining * 0.5 * Double(index) / Double(groups.count)
                await progress(value, "正在合并笔记片段（第 \(round) 轮 \(index + 1)/\(groups.count)）…")
                let message = LLMMessage(text: PromptKit.merge(pieces))
                merged.append(try await draft(message, directory: draftDirectory, round: round, index: index))
            }
            partials = merged
        }
        try Task.checkCancellation()
        await progress(1, partials.count == 1 ? "笔记已生成" : "片段超过合并上限，已按顺序保留全部内容")
        return partials.joined(separator: "\n\n---\n\n")
    }
}

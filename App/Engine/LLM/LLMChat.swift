import Foundation

struct LLMChatTurn: Codable, Sendable {
    var role: String
    var content: String
}

struct LLMAnswer: Codable, Sendable {
    struct Source: Codable, Sendable {
        var text: String
        var sectionTitle: String?
        var startTime: Double?
        var endTime: Double?

        var context: String {
            if let startTime, let endTime {
                return "[转写 - \(startTime.rounded(.down))s~\(endTime.rounded(.down))s]\n\(text)"
            }
            return "[笔记 - \(sectionTitle ?? "内容")]\n\(text)"
        }
    }

    var answer: String
    var sources: [Source]
}

extension LLMClient {
    func ask(question: String, title: String, markdown: String, transcript: Transcript?,
             history: [LLMChatTurn] = []) async throws -> LLMAnswer {
        try Task.checkCancellation()
        let query = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { throw LLMError("请输入问题") }
        let sources = try Self.related(query: query, markdown: markdown, transcript: transcript)
        guard !sources.isEmpty else { throw LLMError("没有找到这条笔记的内容，无法问答") }
        let instruction = """
        你是一个视频笔记问答助手。下面是视频「\(title)」的笔记与转写片段检索结果：

        ---
        \(sources.map(\.context).joined(separator: "\n\n"))
        ---

        回答要求：
        - 只依据上面的笔记与转写内容作答；内容不足时明确说明无法从笔记中确定
        - 回答关于视频具体原话、细节时可引用时间点（秒）
        - 请用中文回答，保持简洁准确
        """
        var messages = [LLMMessage(role: "system", text: instruction)]
        for turn in history.suffix(20) where ["user", "assistant"].contains(turn.role) && !turn.content.isEmpty {
            messages.append(.init(role: turn.role, text: turn.content))
        }
        messages.append(.init(text: query))
        let answer = try await completion(messages, timeout: 240)
        let previews = sources.map { source in
            var preview = source
            preview.text = String(preview.text.prefix(200))
            return preview
        }
        return LLMAnswer(answer: answer, sources: previews)
    }

    /// 安卓 chat.ts 的轻量本地检索。拉丁文字按单词，中文连续文本按二元词，命中分数相同按原文顺序。
    private static func related(query: String, markdown: String, transcript: Transcript?) throws -> [LLMAnswer.Source] {
        let pattern = try NSRegularExpression(pattern: #"[a-z0-9]{2,}|[\u4e00-\u9fff]+"#)
        let lower = query.lowercased()
        var tokens = Set<String>()
        for match in pattern.matches(in: lower, range: NSRange(lower.startIndex..., in: lower)) {
            guard let range = Range(match.range, in: lower) else { continue }
            let word = lower[range]
            if word.first?.isASCII == true || word.count <= 2 {
                tokens.insert(String(word))
            } else {
                for (first, second) in zip(word, word.dropFirst()) {
                    tokens.insert(String([first, second]))
                }
            }
        }

        var entries = [LLMAnswer.Source]()
        let sections = markdown.replacingOccurrences(of: #"\n(?=#{1,3}\s+)"#, with: "\u{0}", options: .regularExpression)
        for section in sections.components(separatedBy: "\u{0}") {
            var text = section.trimmingCharacters(in: .whitespacesAndNewlines)[...]
            let heading = text.prefix { $0 == "#" }
            var title: String?
            if (1...3).contains(heading.count) {
                let first = text.dropFirst(heading.count).prefix(while: { !$0.isNewline })
                title = String(first.trimmingCharacters(in: .whitespaces).prefix(60))
            }
            while !text.isEmpty {
                let part = text.prefix(4000)
                entries.append(.init(text: String(part), sectionTitle: title))
                text = text[part.endIndex...]
            }
        }
        var start: Double?
        var end: Double?
        var buffer = ""
        func flush() {
            guard !buffer.isEmpty else { return }
            entries.append(.init(text: buffer, startTime: start, endTime: end))
            buffer = ""
            start = nil
        }
        for segment in transcript?.segments ?? [] {
            let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { continue }
            start = start ?? segment.start
            end = segment.end
            if !buffer.isEmpty { buffer += " " }
            buffer += text
            if buffer.count >= 600 { flush() }
        }
        flush()
        if transcript?.segments.isEmpty == true, let full = transcript?.fullText, !full.isEmpty {
            entries.append(.init(text: full, startTime: 0, endTime: 0))
        }

        var scored: [(index: Int, score: Int)] = []
        for (index, entry) in entries.enumerated() {
            try Task.checkCancellation()
            let text = (entry.text + " " + (entry.sectionTitle ?? "")).lowercased()
            var score = 0
            for token in tokens where text.contains(token) { score += token.count >= 3 ? 2 : 1 }
            if score > 0 { scored.append((index, score)) }
        }
        if scored.isEmpty { return Array(entries.prefix(8)) }
        scored.sort { $0.score == $1.score ? $0.index < $1.index : $0.score > $1.score }
        return scored.prefix(8).map { entries[$0.index] }
    }
}

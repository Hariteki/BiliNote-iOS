import Foundation

/// 路径只接受管线生成的整数编号。Markdown 里的其他路径不会被映射到本机文件。
struct NoteScreenshot: Identifiable, Sendable {
    let id: Int
    let label: String
    let url: URL
}

/// 笔记正文的分块模型：正文与目录共用同一份块表——目录项（章节锚点）就是「以标题行开头的块」，
/// 点按目录项滚动到对应块的顶部即可，不再需要单独的「大纲」内容。
struct NoteDocument: Sendable {
    enum Part: Sendable {
        case markdown(String)
        case screenshot(NoteScreenshot)
        case formula(String)
    }

    /// 章节锚点：`id` 即对应块的 `Block.id`。
    struct Heading: Identifiable, Hashable, Sendable {
        let id: Int
        let level: Int
        let title: String
    }

    struct Block: Identifiable, Sendable {
        let id: Int
        let part: Part
        /// 块以标题行开头时的章节信息（与 `outline` 中同 id）；其余块为 nil。
        let heading: Heading?
    }

    private(set) var blocks = [Block]()
    /// 目录：只收录 Markdown 标题（`#` ~ `######`，按出现顺序）；代码围栏内的 `#` 不算。
    private(set) var outline = [Heading]()
    private(set) var screenshots = [NoteScreenshot]()

    /// 普通块（无标题的续段 / 公式 / 截图）与上一块之间的间距；标题块的上边距按级别见 `NotePage.gapBefore`。
    static let blockGap: CGFloat = 12

    /// 目录缩进层级：相对最浅标题归一化（最浅 = 0，逐级 +1，显示最多 2 级）。
    var outlineDepths: [Int] {
        guard let shallowest = outline.map(\.level).min() else { return [] }
        return outline.map { min(2, max(0, $0.level - shallowest)) }
    }

    /// 分块时跳过代码示例，避免把示例中的公式、图片标记变成实际内容。
    private static let tokens = try! NSRegularExpression(pattern:
        #"(?ms)^ {0,3}(\x60{3,}|~{3,})[^\n]*\n.*?(?:^ {0,3}\1[ \t]*$|\z)|\x60+[^\n\x60]*\x60+|!\[([^\]\n]*)\]\(/local-img/([0-9]+)\)|(?<!\\)\$\$(.+?)(?<!\\)\$\$|\\\[(.+?)\\\]"#)

    init(markdown: String, directory: URL) {
        let body = markdown.replacingOccurrences(of: #"^>\s*来源链接：[^\n]*\n*"#, with: "", options: .regularExpression)
        var blocks = [Block]()
        var outline = [Heading]()
        var shots = [NoteScreenshot]()

        func append(_ part: Part, heading: (level: Int, title: String)?) {
            let id = blocks.count
            var chapter: Heading?
            if case .markdown = part, let heading {
                let item = Heading(id: id, level: heading.level, title: heading.title)
                outline.append(item)
                chapter = item
            }
            blocks.append(Block(id: id, part: part, heading: chapter))
        }

        func addText(_ text: Substring) {
            for section in Self.sections(String(text)) {
                append(.markdown(section.source), heading: section.heading)
            }
        }

        var cursor = body.startIndex
        for match in Self.tokens.matches(in: body, range: NSRange(body.startIndex..., in: body)) {
            guard let range = Range(match.range, in: body) else { continue }
            if let number = Range(match.range(at: 3), in: body), let id = Int(body[number]),
               let caption = Range(match.range(at: 2), in: body) {
                addText(body[cursor..<range.lowerBound])
                let item = NoteScreenshot(id: id, label: caption.isEmpty ? "原片截图" : String(body[caption]),
                                          url: directory.appending(path: "images/\(id).jpg"))
                append(.screenshot(item), heading: nil)
                if !shots.contains(where: { $0.id == id }) { shots.append(item) }
            } else if let formula = Range(match.range(at: 4), in: body) ?? Range(match.range(at: 5), in: body) {
                addText(body[cursor..<range.lowerBound])
                append(.formula(String(body[formula])), heading: nil)
            } else { continue }
            cursor = range.upperBound
        }
        addText(body[cursor...])
        self.blocks = blocks
        self.outline = outline
        self.screenshots = shots
    }

    // MARK: - 按标题行切分章节

    private static let atxHeading = try! NSRegularExpression(pattern: #"^ {0,3}(#{1,6})(?:[ \t]+(.*?))?[ \t]*$"#)

    /// 把一段 Markdown 按 ATX 标题行切成章节块；围栏代码块内部的 `#` 不切分。
    /// 每段若以标题行开头则带 `heading`，否则是序言或上一块被公式/截图切开后的续段。
    static func sections(_ text: String) -> [(source: String, heading: (level: Int, title: String)?)] {
        var result: [(source: String, heading: (level: Int, title: String)?)] = []
        var lines: [String] = []
        var chapter: (level: Int, title: String)?
        var fence: (mark: Character, length: Int)?

        func flush() {
            defer { lines = []; chapter = nil }
            guard !lines.isEmpty else { return }
            let source = lines.joined(separator: "\n").trimmingCharacters(in: .newlines)
            guard !source.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            result.append((source, chapter))
        }

        for raw in text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            let leading = raw.prefix(while: { $0 == " " }).count
            let candidate = leading <= 3 ? String(raw.dropFirst(leading)) : nil

            if let open = fence {
                // 闭合围栏：同字符、长度不小于开启围栏、其后只有空白
                if let candidate, candidate.first == open.mark {
                    let marks = candidate.prefix(while: { $0 == open.mark })
                    let rest = candidate.dropFirst(marks.count)
                    if marks.count >= open.length, rest.allSatisfy({ $0 == " " || $0 == "\t" }) {
                        fence = nil
                    }
                }
                lines.append(raw)
                continue
            }

            if let candidate, let first = candidate.first, first == "`" || first == "~" {
                let marks = candidate.prefix(while: { $0 == first })
                if marks.count >= 3 {
                    fence = (first, marks.count)
                    lines.append(raw)
                    continue
                }
            }

            if let candidate, let parsed = headingLine(candidate) {
                flush()
                chapter = parsed
                lines = [raw]
                continue
            }
            lines.append(raw)
        }
        flush()
        return result
    }

    /// 解析 ATX 标题行（入参已去掉至多 3 个前导空格）；闭合的 `###` 序列会被去掉。
    private static func headingLine(_ candidate: String) -> (level: Int, title: String)? {
        let ns = candidate as NSString
        guard let match = atxHeading.firstMatch(in: candidate, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let level = ns.substring(with: match.range(at: 1)).count
        guard match.range(at: 2).location != NSNotFound else { return nil }
        var title = ns.substring(with: match.range(at: 2))
        title = title.replacingOccurrences(of: #"[ \t]+#+[ \t]*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return nil }
        return (level, title)
    }

    /// 只在分享或复制时嵌入原片截图，导出的 Markdown 离开应用后仍可独立打开。
    static func portable(markdown: String, directory: URL) async throws -> String {
        var result = ""
        var cursor = markdown.startIndex
        for match in tokens.matches(in: markdown, range: NSRange(markdown.startIndex..., in: markdown)) {
            try Task.checkCancellation()
            guard let number = Range(match.range(at: 3), in: markdown), let id = Int(markdown[number]),
                  let range = Range(match.range, in: markdown),
                  let label = Range(match.range(at: 2), in: markdown) else { continue }
            result += markdown[cursor..<range.lowerBound]
            if let data = try? Data(contentsOf: directory.appending(path: "images/\(id).jpg")) {
                result += "![\(markdown[label])](data:image/jpeg;base64,\(data.base64EncodedString()))"
            } else {
                result += "[\(markdown[label]) · 图片不可用]"
            }
            cursor = range.upperBound
        }
        result += markdown[cursor...]
        return result
    }
}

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
        let intentID: Int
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
    /// 目录：只收录 Markdown 标题（ATX 和 Setext，按出现顺序）；代码围栏内的 `#` 不算。
    private(set) var outline = [Heading]()
    private(set) var screenshots = [NoteScreenshot]()

    /// 普通块（无标题的续段 / 公式 / 截图）与上一块之间的间距；标题块的上边距按级别见 `NotePage.gapBefore`。
    static let blockGap: CGFloat = 12

    /// 目录缩进层级：相对最浅标题归一化（最浅 = 0，逐级 +1，显示最多 2 级）。
    var outlineDepths: [Int] {
        guard let shallowest = outline.map(\.level).min() else { return [] }
        return outline.map { min(2, max(0, $0.level - shallowest)) }
    }

    /// 正文、目录共用同一次 Foundation Markdown 解析。换封面、字号时只重新排版。
    let parsed: AttributedString?
    let source: String
    let inlineFormulas: [String]
    let blockFormulas: [String]

    // 开闭围栏必须同字符，闭合长度可大于开启长度。反向引用保留开启长度和字符。
    static let codePattern = #"(?ms)^ {0,3}(([`~])\2{2,}+)[^\n]*\n.*?(?:^ {0,3}\1\2*[ \t]*$|\z)|\x60+[^\n\x60]*\x60+"#
    // 行内公式不跨行：跨行会打乱 `lines` 行号与标题的对应关系。
    static let inlinePattern = #"(?<![\\$])\$(?![\s$])(?<inlineDollar>[^$\n]*?\S)(?<!\\)\$(?!\$)|\\\((?<inlineParen>[^\n]+?)\\\)"#
    private static let tokens = try! NSRegularExpression(pattern: codePattern +
        #"|!\[(?<caption>[^\]\n]*)\]\(/local-img/(?<imageID>[0-9]+)\)|(?<!\\)\$\$(?<displayDollar>.+?)(?<!\\)\$\$|\\\[(?<displayBracket>.+?)\\\]|"# + inlinePattern)

    init(markdown: String, directory: URL) {
        let body = markdown.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: #"^>\s*来源链接：[^\n]*\n*"#, with: "", options: .regularExpression)
        var source = ""
        var inlineFormulas = [String]()
        var blockFormulas = [String]()
        var shots = [NoteScreenshot]()
        // 记录预处理后的行号与原文的对应关系，目录标题按解析器识别的起始行分块。
        var lines = [""]
        var attachments = [Int: Part]()
        func appendText(_ text: Substring) {
            source += text
            let pieces = text.split(separator: "\n", omittingEmptySubsequences: false)
            lines[lines.count - 1] += pieces[0]
            lines.append(contentsOf: pieces.dropFirst().map(String.init))
        }
        func appendAttachment(_ part: Part, language: String, index: Int) {
            let marker = "\n\n```\(language)\n\(index)\n```\n\n"
            source += marker
            attachments[lines.count + 1] = part
            lines += Array(repeating: "", count: marker.count(where: { $0 == "\n" }))
        }

        var cursor = body.startIndex
        for match in Self.tokens.matches(in: body, range: NSRange(body.startIndex..., in: body)) {
            guard let range = Range(match.range, in: body) else { continue }
            if let number = Range(match.range(withName: "imageID"), in: body), let id = Int(body[number]),
               let caption = Range(match.range(withName: "caption"), in: body) {
                appendText(body[cursor..<range.lowerBound])
                let item = NoteScreenshot(id: id, label: caption.isEmpty ? "原片截图" : String(body[caption]),
                                          url: directory.appending(path: "images/\(id).jpg"))
                appendAttachment(.screenshot(item), language: "aurashot", index: id)
                if !shots.contains(where: { $0.id == id }) { shots.append(item) }
            } else if let formula = Range(match.range(withName: "displayDollar"), in: body)
                        ?? Range(match.range(withName: "displayBracket"), in: body) {
                appendText(body[cursor..<range.lowerBound])
                let latex = String(body[formula])
                appendAttachment(.formula(latex), language: "auramath", index: blockFormulas.count)
                blockFormulas.append(latex.trimmingCharacters(in: .whitespacesAndNewlines))
            } else if let formula = Range(match.range(withName: "inlineDollar"), in: body)
                        ?? Range(match.range(withName: "inlineParen"), in: body) {
                appendText(body[cursor..<range.lowerBound])
                lines[lines.count - 1] += body[range]
                source += "`AURAINLINE\(inlineFormulas.count)X`"
                inlineFormulas.append(body[formula].trimmingCharacters(in: .whitespaces))
            } else { continue }
            cursor = range.upperBound
        }
        appendText(body[cursor...])
        self.screenshots = shots
        self.inlineFormulas = inlineFormulas
        self.blockFormulas = blockFormulas
        self.source = body
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .full, appliesSourcePositionAttributes: true)
        parsed = source.isEmpty ? nil : try? AttributedString(markdown: source, options: options)

        var headings = [Int: (intentID: Int, level: Int, title: String)]()
        if let parsed {
            var lastID: Int?
            var startLine = 0
            for run in parsed.runs {
                guard let components = run.presentationIntent?.components, components.count == 1,
                      let first = components.first, case .header(let level) = first.kind else { continue }
                if first.identity != lastID {
                    guard let line = run.markdownSourcePosition?.startLine else { continue }
                    startLine = line
                    lastID = first.identity
                    headings[line] = (first.identity, level, "")
                }
                let text = String(parsed[run.range].characters)
                if run.inlinePresentationIntent?.contains(.code) == true, let i = Self.inlineFormulaIndex(text),
                   inlineFormulas.indices.contains(i) {
                    headings[startLine]?.title += inlineFormulas[i]
                } else {
                    headings[startLine]?.title += text
                }
            }
        }

        var blocks = [Block]()
        var chapter: Heading?
        var start = 0
        func flush(to end: Int) {
            let text = lines[start..<end].joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !text.trimmingCharacters(in: .whitespaces).isEmpty {
                blocks.append(Block(id: blocks.count, part: .markdown(text), heading: chapter))
            }
            chapter = nil
        }
        for i in lines.indices {
            if let part = attachments[i + 1] {
                flush(to: i)
                blocks.append(Block(id: blocks.count, part: part, heading: nil))
                start = i + 1
            } else if let item = headings[i + 1] {
                flush(to: i)
                chapter = Heading(id: blocks.count, intentID: item.intentID, level: item.level, title: item.title)
                start = i
            }
        }
        flush(to: lines.count)
        self.blocks = blocks
        self.outline = blocks.compactMap(\.heading)
    }

    static func inlineFormulaIndex(_ text: String) -> Int? {
        guard text.hasPrefix("AURAINLINE"), text.hasSuffix("X") else { return nil }
        let digits = text.dropFirst("AURAINLINE".count).dropLast()
        guard !digits.isEmpty, digits.allSatisfy(\.isNumber) else { return nil }
        return Int(digits)
    }

    /// 只在分享或复制时嵌入原片截图，导出的 Markdown 离开应用后仍可独立打开。
    static func portable(markdown: String, directory: URL) async throws -> String {
        var result = ""
        var cursor = markdown.startIndex
        for match in tokens.matches(in: markdown, range: NSRange(markdown.startIndex..., in: markdown)) {
            try Task.checkCancellation()
            guard let number = Range(match.range(withName: "imageID"), in: markdown), let id = Int(markdown[number]),
                  let range = Range(match.range, in: markdown),
                  let label = Range(match.range(withName: "caption"), in: markdown) else { continue }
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

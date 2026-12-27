import Foundation

/// 路径只接受管线生成的整数编号。Markdown 里的其他路径不会被映射到本机文件。
struct NoteScreenshot: Identifiable, Sendable {
    let id: Int
    let label: String
    let url: URL
}

struct NoteDocument: Sendable {
    enum Part: Sendable {
        case markdown(String)
        case screenshot(NoteScreenshot)
        case formula(String)
    }

    struct Topic: Identifiable, Sendable {
        let id: Int
        let title: String
        var children: [Topic]?
    }

    private(set) var parts = [Part]()
    private(set) var screenshots = [NoteScreenshot]()
    private(set) var topics = [Topic]()

    /// 分块时跳过代码示例，避免把示例中的公式、图片标记变成实际内容。
    private static let tokens = try! NSRegularExpression(pattern:
        #"(?ms)^ {0,3}(\x60{3,}|~{3,})[^\n]*\n.*?(?:^ {0,3}\1[ \t]*$|\z)|\x60+[^\n\x60]*\x60+|!\[([^\]\n]*)\]\(/local-img/([0-9]+)\)|(?<!\\)\$\$(.+?)(?<!\\)\$\$|\\\[(.+?)\\\]"#)

    init(markdown: String, directory: URL) {
        let body = markdown.replacingOccurrences(of: #"^>\s*来源链接：[^\n]*\n*"#, with: "", options: .regularExpression)
        var cursor = body.startIndex
        func addText(_ text: Substring) {
            let value = text.trimmingCharacters(in: .newlines)
            if !value.trimmingCharacters(in: .whitespaces).isEmpty { parts.append(.markdown(value)) }
        }
        for match in Self.tokens.matches(in: body, range: NSRange(body.startIndex..., in: body)) {
            guard let range = Range(match.range, in: body) else { continue }
            if let number = Range(match.range(at: 3), in: body), let id = Int(body[number]),
               let caption = Range(match.range(at: 2), in: body) {
                addText(body[cursor..<range.lowerBound])
                let item = NoteScreenshot(id: id, label: caption.isEmpty ? "原片截图" : String(body[caption]),
                                          url: directory.appending(path: "images/\(id).jpg"))
                parts.append(.screenshot(item))
                if !screenshots.contains(where: { $0.id == id }) { screenshots.append(item) }
            } else if let formula = Range(match.range(at: 4), in: body) ?? Range(match.range(at: 5), in: body) {
                addText(body[cursor..<range.lowerBound])
                parts.append(.formula(String(body[formula])))
            } else { continue }
            cursor = range.upperBound
        }
        addText(body[cursor...])

        // 仅把标题和列表项纳入大纲，正文和代码块留在笔记分段。
        let outline = Self.tokens.stringByReplacingMatches(in: body, range: NSRange(body.startIndex..., in: body), withTemplate: "")
        topics = Self.outline(outline)
    }

    private static func outline(_ source: String) -> [Topic] {
        var stack = [(level: Int, item: Topic)]()
        var roots = [Topic]()
        func closeTopic() {
            let current = stack.removeLast().item
            if stack.isEmpty { roots.append(current) }
            else {
                let parent = stack.count - 1
                if stack[parent].item.children == nil { stack[parent].item.children = [] }
                stack[parent].item.children?.append(current)
            }
        }
        for (index, line) in source.split(whereSeparator: \.isNewline).enumerated() {
            let content = line.drop(while: \.isWhitespace)
            let marks = content.prefix(while: { $0 == "#" })
            let number = content.prefix(while: \.isNumber)
            let level: Int, title: Substring
            if (1...6).contains(marks.count), content.dropFirst(marks.count).first?.isWhitespace == true {
                level = marks.count
                title = content.dropFirst(level)
            } else if ["- ", "* ", "+ "].contains(where: content.hasPrefix) {
                level = 7 + min(12, line.count - content.count)
                title = content.dropFirst(2)
            } else if !number.isEmpty, content.dropFirst(number.count).hasPrefix(". ") {
                level = 7 + min(12, line.count - content.count)
                title = content.dropFirst(number.count + 2)
            } else { continue }
            let label = title.trimmingCharacters(in: .whitespaces)
            guard !label.isEmpty else { continue }
            while let last = stack.last, last.level >= level { closeTopic() }
            stack.append((level, Topic(id: index, title: label)))
        }
        while !stack.isEmpty { closeTopic() }
        return roots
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

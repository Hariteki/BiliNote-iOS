import Foundation

enum Postprocess {
    typealias Screenshot = @Sendable (_ seconds: Int, _ index: Int) async throws -> Void

    /// 提取成功才发布 /local-img/N。重复标记共用一张图，单张失败降级为原片跳转。
    static func note(markdown: String, sourceURL: String, screenshot: Screenshot? = nil) async throws -> String {
        try Task.checkCancellation()
        let source = sourceURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"\*?(Content|Screenshot)-(?:\[([0-9]{2,}:[0-5][0-9])\]|([0-9]{2,}:[0-5][0-9])(?![0-9]))"#
        let regex = try NSRegularExpression(pattern: pattern)
        let matches = regex.matches(in: markdown, range: NSRange(markdown.startIndex..., in: markdown))
        var index = 0
        var replacements: [Int: String] = [:]
        var result = ""
        var cursor = markdown.startIndex
        for match in matches {
            try Task.checkCancellation()
            let group = match.range(at: 2).location == NSNotFound ? 3 : 2
            guard let marker = Range(match.range, in: markdown),
                  let label = Range(match.range(at: group), in: markdown),
                  let kind = Range(match.range(at: 1), in: markdown),
                  let minutes = Int(markdown[label].dropLast(3)), minutes <= (Int.max - 59) / 60,
                  let remainder = Int(markdown[label].suffix(2)) else { continue }
            let seconds = minutes * 60 + remainder
            result += markdown[cursor..<marker.lowerBound]
            cursor = marker.upperBound
            let time = String(markdown[label])
            var replacement = link(time: time, seconds: seconds, source: source)
            if markdown[kind] == "Screenshot", let screenshot {
                if let cached = replacements[seconds] {
                    replacement = cached
                } else {
                    do {
                        try await screenshot(seconds, index)
                        replacement = "![截图 \(time)](/local-img/\(index))"
                        index += 1
                    } catch {
                        if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
                        try Task.checkCancellation()
                    }
                    replacements[seconds] = replacement
                }
            }
            result += replacement
        }
        result += markdown[cursor...]
        try Task.checkCancellation()
        guard !source.isEmpty else { return result }
        let header = "> 来源链接：\(source)"
        var lines = result.components(separatedBy: "\n")
        guard let first = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            return header
        }
        let line = lines[first].trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("> 来源链接：") || line.hasPrefix("来源链接：") {
            lines[first] = header
            return lines.joined(separator: "\n")
        }
        return "\(header)\n\n\(result)"
    }

    private static func link(time: String, seconds: Int, source: String) -> String {
        guard !source.isEmpty, var parts = URLComponents(string: source) else { return time }
        parts.fragment = nil
        var query = (parts.queryItems ?? []).filter { $0.name != "t" }
        query.append(.init(name: "t", value: String(seconds)))
        parts.queryItems = query
        guard let url = parts.string else { return time }
        return "[原片 @ \(time)](\(url))"
    }
}

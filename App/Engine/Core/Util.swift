import Foundation
import CryptoKit

/// 通用小工具（对应安卓 BiliApi/HttpClient 里的散件）
enum Util {

    /// 仅用于兼容 WBI 查询参数的摘要格式。
    static func md5Hex(_ s: String) -> String {
        let d = Insecure.MD5.hash(data: Data(s.utf8))
        return d.map { String(format: "%02x", $0) }.joined()
    }

    /// 把 http 开头的图片地址换成 https，不然 https 页面里加载会被拦
    static func httpsUrl(_ url: String?) -> String {
        guard let url else { return "" }
        if url.hasPrefix("//") { return "https:" + url }
        if url.hasPrefix("http://") { return "https://" + url.dropFirst(7) }
        return url
    }

    /// 取 URL 最后一段去掉扩展名（nav 接口里的 img_key / sub_key 就是这么提取的）
    static func fileKey(_ url: String?) -> String {
        guard let url, !url.isEmpty else { return "" }
        let name = URL(string: url)?.lastPathComponent ?? ""
        if let dot = name.lastIndex(of: ".") { return String(name[..<dot]) }
        return name
    }
}

/// NSRegularExpression 薄封装：和 Java Matcher 语义最接近，移植时少一层心智负担
struct RX: Sendable {
    let re: NSRegularExpression

    init?(_ pattern: String, options: NSRegularExpression.Options = []) {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
        self.re = re
    }

    /// 第一个匹配 →（整段命中, 捕获组列表）。没有匹配返回 nil
    func first(_ s: String) -> (full: String, groups: [String])? {
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        var groups: [String] = []
        for i in 1..<m.numberOfRanges {
            if m.range(at: i).location != NSNotFound {
                groups.append(ns.substring(with: m.range(at: i)))
            } else {
                groups.append("")
            }
        }
        return (ns.substring(with: m.range), groups)
    }
}

enum BiliError: LocalizedError {
    case network(String)
    case api(code: Int?, message: String)
    case badInput(String)
    case noAudio
    case noVideoStream
    case decode(String)

    var errorDescription: String? {
        switch self {
        case .network(let m), .badInput(let m): return m
        case .noAudio: return "该视频没有音轨"
        case .api(_, let m): return m
        case .noVideoStream: return "未获取到可用的 MP4 视频流"
        case .decode(let m): return "解析接口返回失败：\(m)"
        }
    }
}

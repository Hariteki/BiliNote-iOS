import Foundation

/// 表单/查询串编码：必须逐字节复刻 Java URLEncoder.encode(s, "UTF-8")，
/// 否则 WBI 签名算出来的 w_rid 和安卓/网页端对不上。
/// Java 规则：A-Za-z0-9 与 ". - * _" 原样保留，空格变 "+"，其余按 UTF-8 每字节 %XX（大写）。
enum FormEncode {

    static func javaEncode(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        for b in s.utf8 {
            switch b {
            case 0x30...0x39, 0x41...0x5A, 0x61...0x7A, 0x2E, 0x2D, 0x2A, 0x5F:
                out.append(Character(UnicodeScalar(b)))
            case 0x20:
                out.append("+")
            default:
                out.append(String(format: "%%%02X", b))
            }
        }
        return out
    }

    /// WBI 签名专用：官方 JS 先 encodeURIComponent（空格 %20），
    /// 安卓那边等价写法是 URLEncoder 后把 "+" 换回 "%20"，并先剔除 !'()* 这几个字符
    static func wbiValue(_ v: String) -> String {
        let stripped = v.replacingOccurrences(of: "[!'()*]", with: "", options: [.regularExpression])
        return javaEncode(stripped).replacingOccurrences(of: "+", with: "%20")
    }
}

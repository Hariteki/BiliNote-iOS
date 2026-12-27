import Foundation

actor WBISigner {
    private var cached: (key: String, until: ContinuousClock.Instant)?

    // Android MIXIN_KEY_ENC_TAB 只用前 32 项。
    private static let indices = [
        46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35,
        27, 43, 5, 49, 33, 9, 42, 19, 29, 28, 14, 39, 12, 38, 41, 13
    ]

    static func mixinKey(img: String, sub: String) throws -> String {
        let bytes = Array((img + sub).utf8)
        guard img.utf8.count == 32, sub.utf8.count == 32,
              bytes.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }) else {
            throw BiliError.decode("未获取到 WBI 参数")
        }
        return String(decoding: indices.map { bytes[$0] }, as: UTF8.self)
    }

    static func buildQuery(_ params: [String: String], wts: Int, key: String) -> String {
        var values = params
        values["wts"] = String(wts)
        let query = values.keys.sorted().map {
            FormEncode.javaEncode($0) + "=" + FormEncode.wbiValue(values[$0] ?? "")
        }.joined(separator: "&")
        return query + "&w_rid=" + Util.md5Hex(query + key)
    }

    func key(from nav: @Sendable () async throws -> NavData) async throws -> String {
        if let cached, cached.until > .now { return cached.key }
        let images = try await nav().wbiImg
        let key = try Self.mixinKey(img: Util.fileKey(images?.imgUrl), sub: Util.fileKey(images?.subUrl))
        cached = (key, .now.advanced(by: .seconds(3600)))
        return key
    }
}

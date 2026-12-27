import Foundation

/// B 站 Cookie 仓库（对应安卓 BiliApi 的 parseCookie/joinCookie/mergeSetCookies/saveLoginCookie 一套），
/// 持久化在 Keychain。安卓存 SharedPreferences，iOS 按 R5 换 Keychain，逻辑保持 1:1。
actor CookieStore {

    static let shared = CookieStore()

    private static let account = "bili_cookie"
    static let unameKey = "bili_uname"

    private var map: [String: String] = [:]
    private var loaded = false

    // MARK: 解析/序列化（纯函数，可单测）

    static func parse(_ cookie: String) -> [String: String] {
        var map: [String: String] = [:]
        for part in cookie.components(separatedBy: ";") {
            let p = part.trimmingCharacters(in: .whitespaces)
            if p.isEmpty { continue }
            guard let idx = p.firstIndex(of: "="), idx != p.startIndex else { continue }
            let k = String(p[..<idx]).trimmingCharacters(in: .whitespaces)
            let v = String(p[p.index(after: idx)...]).trimmingCharacters(in: .whitespaces)
            if !k.isEmpty { map[k] = v }
        }
        return map
    }

    static func join(_ map: [String: String]) -> String {
        map.keys.sorted().map { "\($0)=\(map[$0] ?? "")" }.joined(separator: "; ")
    }

    // MARK: 读写

    private func ensureLoaded() {
        if loaded { return }
        loaded = true
        if let data = Keychain.read(Self.account), let s = String(data: data, encoding: .utf8) {
            map = Self.parse(s)
        }
    }

    /// 仅供隔离测试使用，避免改动已有登录。
    init(temporary: [String: String]? = nil) {
        persistent = temporary == nil
        if let temporary {
            map = temporary
            loaded = true
        }
    }
    private let persistent: Bool

    func cookieString() -> String {
        ensureLoaded()
        return Self.join(map)
    }

    func hasValue(_ name: String) -> Bool {
        ensureLoaded()
        return !(map[name] ?? "").isEmpty
    }

    func cachedLogin() -> LoginState {
        guard hasValue("SESSDATA") else { return .init() }
        let name = persistent ? UserDefaults.standard.string(forKey: Self.unameKey) : nil
        return LoginState(loggedIn: true, uname: name ?? "已登录")
    }

    func updateName(_ name: String) {
        if persistent, hasValue("SESSDATA") {
            UserDefaults.standard.set(name, forKey: Self.unameKey)
        }
    }

    /// 仅提交官方登录会话的凭据。游客请求即使晚到也不能覆盖账号。
    func merge(httpCookies: [HTTPCookie], login: Bool) throws {
        try Task.checkCancellation()
        ensureLoaded()
        var incoming: [String: String] = [:]
        for c in httpCookies where !c.value.isEmpty && (c.expiresDate ?? .distantFuture) > Date() {
            let domain = c.domain.lowercased()
            guard domain == "bilibili.com" || domain.hasSuffix(".bilibili.com") else { continue }
            if login || ["buvid3", "buvid4", "b_nut", "b_lsid"].contains(c.name) {
                incoming[c.name] = c.value
            }
        }
        if login && incoming["SESSDATA"] == nil {
            throw BiliError.badInput("尚未收到登录凭据，请重新登录")
        }
        if incoming.isEmpty { return }
        var next = login ? incoming : map.merging(incoming) { old, _ in old }
        if login {
            for key in ["buvid3", "buvid4"] where next[key] == nil { next[key] = map[key] }
        }
        guard !persistent || Keychain.write(Data(Self.join(next).utf8), Self.account) else {
            throw BiliError.badInput("无法保存登录信息，请解锁设备后重试")
        }
        map = next
        if login && persistent { UserDefaults.standard.removeObject(forKey: Self.unameKey) }
    }

    func logout() throws {
        guard !persistent || Keychain.delete(Self.account) else {
            throw BiliError.badInput("无法清除登录信息，请解锁设备后重试")
        }
        map.removeAll()
        loaded = true
        if persistent { UserDefaults.standard.removeObject(forKey: Self.unameKey) }
    }
}

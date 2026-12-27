import Foundation

/// 轻量 HTTP 层（对应安卓 HttpClient.java）：
/// - API 请求手动管 Cookie 头（和安卓 headers() 行为完全一致，域间不串 cookie）
/// - 媒体走独立下载会话，不转发用户凭据
/// - 游客 buvid3 / 登录流程用独立的开启 cookieStorage 的 session，从 storage 收 cookie，
///   避免 iOS 上多值 Set-Cookie 头被合并成一行导致解析残缺

struct HttpResponse: Sendable {
    var status = 0
    var body = ""
    var error: String?
    var finalUrl = ""
}

struct HttpKit: Sendable {

    static let shared = HttpKit()

    /// API 会话：不开自动 cookie，Cookie 头由 CookieStore 手动注入
    let session: URLSession
    let retryDelay: Duration

    init(session: URLSession = apiSession, retryDelay: Duration = .seconds(1)) {
        self.session = session
        self.retryDelay = retryDelay
    }

    static let apiSession: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.timeoutIntervalForRequest = 30
        c.timeoutIntervalForResource = 600
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.urlCache = nil
        return URLSession(configuration: c, delegate: SafeRedirect(), delegateQueue: nil)
    }()

    // MARK: 基础请求

    func request(method: String, url: String, headers: [String: String],
                 body: Data? = nil, timeout: TimeInterval) async -> HttpResponse {
        var res = HttpResponse()
        guard let u = URL(string: url) else {
            res.error = "无效的 URL：\(url)"
            return res
        }
        var req = URLRequest(url: u, timeoutInterval: max(timeout, 5))
        req.httpMethod = method
        req.httpBody = body
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        req.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        do {
            let (data, resp) = try await session.data(for: req)
            if let h = resp as? HTTPURLResponse {
                res.status = h.statusCode
                res.finalUrl = h.url?.absoluteString ?? url
            }
            // HTTP 4xx/5xx 也照常返回 body，和安卓读 ErrorStream 的行为一致
            res.body = String(decoding: data, as: UTF8.self)
            return res
        } catch {
            res.error = error.localizedDescription
            return res
        }
    }

    func get(url: String, headers: [String: String], timeout: TimeInterval) async -> HttpResponse {
        await request(method: "GET", url: url, headers: headers, body: nil, timeout: timeout)
    }

    /// B 站接口偶尔返回空内容，自动重试两次（隔 1 秒）；还不行就抛出看得懂的提示
    func getApiJson(_ url: String, headers: [String: String], timeout: TimeInterval) async throws -> Data {
        for attempt in 0..<3 {
            if attempt > 0 {
                try await Task.sleep(for: retryDelay)
            }
            let res = await get(url: url, headers: headers, timeout: timeout)
            try Task.checkCancellation()
            if res.error != nil { continue }
            let body = res.body.trimmingCharacters(in: .whitespacesAndNewlines)
            if body.isEmpty { continue }
            guard let data = body.data(using: .utf8),
                  (try? JSONSerialization.jsonObject(with: data)) != nil else { continue }
            return data
        }
        throw BiliError.network("网络开小差了，请稍后重试")
    }

    // MARK: 游客 Cookie（buvid3）

    /// 请求 B 站首页拿游客 buvid3 等 cookie。用独立 session + 自有 cookieStorage，
    /// 完成后从 storage 里取 .bilibili.com 域的 cookie 交回。
    func fetchGuestCookies(referer: String = "https://www.bilibili.com/") async throws -> [HTTPCookie] {
        let c = URLSessionConfiguration.ephemeral
        guard let storage = c.httpCookieStorage else { return [] }
        c.httpShouldSetCookies = true
        c.timeoutIntervalForRequest = 15
        let session = URLSession(configuration: c)
        defer { session.finishTasksAndInvalidate() }
        guard let u = URL(string: referer) else { throw BiliError.network("无效的 URL") }
        var req = URLRequest(url: u, timeoutInterval: 15)
        req.setValue(BiliUA.ua, forHTTPHeaderField: "User-Agent")
        req.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
        let (_, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code < 400 else { throw BiliError.network("获取游客 Cookie 失败 HTTP \(code)") }
        var out: [HTTPCookie] = []
        for host in ["https://www.bilibili.com", "https://api.bilibili.com", "https://passport.bilibili.com"] {
            if let url = URL(string: host) {
                out.append(contentsOf: storage.cookies(for: url) ?? [])
            }
        }
        return out
    }

}

/// 短链可跳转到官方视频页。含凭据的 API 请求禁止跳转到其它来源。
private final class SafeRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        let origin = task.originalRequest
        let sensitive = origin?.value(forHTTPHeaderField: "Cookie") != nil
            || origin?.value(forHTTPHeaderField: "Authorization") != nil
        let sameOrigin = origin?.url?.host == request.url?.host && origin?.url?.port == request.url?.port
            && origin?.url?.scheme == request.url?.scheme
        completionHandler(sensitive && !sameOrigin ? nil : request)
    }
}

enum BiliUA {
    /// 和安卓保持完全一致的桌面 UA（部分接口对移动端 UA 行为不同）
    static let ua = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"
}

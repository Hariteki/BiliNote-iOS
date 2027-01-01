import Foundation

struct BiliApi: Sendable {
    static let shared = BiliApi()
    static let home = "https://www.bilibili.com/"
    static let video = home + "video/"
    static let api = "https://api.bilibili.com/x/"
    private static let bv = RX("(?i)BV[0-9A-Za-z]{10}(?![0-9A-Za-z])")!
    private static let av = RX("(?i)av([0-9]+)")!
    private static let page = RX("[?&]p=([0-9]+)")!
    private static let link = RX(#"(?i)https?://[^\s，,。；;、"'<>]+"#)!

    let http: HttpKit
    let cookies: CookieStore
    let signer = WBISigner()

    init(http: HttpKit = .shared, cookies: CookieStore = .shared) {
        self.http = http
        self.cookies = cookies
    }

    static func headers(referer: String = home) -> [String: String] {
        ["User-Agent": BiliUA.ua, "Referer": referer,
         "Accept": "application/json, text/plain, */*", "Accept-Language": "zh-CN,zh;q=0.9,en;q=0.8"]
    }

    private func get<T: Decodable>(_ path: String, referer: String = home, as type: T.Type) async throws -> ApiEnvelope<T> {
        var headers = Self.headers(referer: referer)
        let cookie = await cookies.cookieString()
        if !cookie.isEmpty { headers["Cookie"] = cookie }
        let bytes = try await http.getApiJson(Self.api + path, headers: headers, timeout: 20)
        return try BiliJSON.decode(ApiEnvelope<T>.self, from: bytes)
    }

    private func ensureGuest() async {
        if await cookies.hasValue("buvid3") { return }
        if let values = try? await http.fetchGuestCookies() {
            try? await cookies.merge(httpCookies: values, login: false)
        }
    }

    func nav() async throws -> NavData {
        let envelope = try await get("web-interface/nav", as: NavData.self)
        if envelope.code == -101, let data = envelope.data { return data }
        return try envelope.requireData("获取账号信息")
    }

    private func query(_ params: [String: String]) async throws -> String {
        let key = try await signer.key { try await nav() }
        return WBISigner.buildQuery(params, wts: Int(Date().timeIntervalSince1970), key: key)
    }

    private static func bvid(_ text: String) -> String? {
        bv.first(text).map { "BV" + $0.full.dropFirst(2) }
    }

    static func normalizeInputUrl(_ input: String) -> String {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let part = page.first(text)?.groups.first
        var url: String
        if let link = link.first(text) {
            url = link.full.replacingOccurrences(of: #"[)\]}】）]+$"#, with: "", options: .regularExpression)
        } else if let id = bvid(text) {
            url = video + id
        } else if let aid = av.first(text)?.groups.first {
            url = video + "av" + aid
        } else {
            return text
        }
        if let part, page.first(url) == nil {
            url += (url.contains("?") ? "&p=" : "?p=") + part
        }
        return url
    }

    static func isShort(_ value: String) -> Bool {
        guard let url = URL(string: value), let host = url.host?.lowercased(),
              ["http", "https"].contains(url.scheme?.lowercased()),
              url.user == nil, url.password == nil, url.port == nil else { return false }
        return ["b23.tv", "bili2233.cn"].contains(host)
    }

    static func accepts(_ text: String) -> Bool {
        let url = normalizeInputUrl(text)
        return bvid(url) != nil || av.first(url) != nil || isShort(url)
    }

    struct VideoKey: Hashable {
        let id: String
        let part: Int
    }

    static func partNumber(_ url: String) -> Int {
        max(1, page.first(url)?.groups.first.flatMap(Int.init) ?? 1)
    }

    /// 只用于比较。保留原链接以便打开和解析短链，BV 正文区分大小写。
    static func videoKey(_ url: String) -> VideoKey {
        let part = partNumber(url)
        if !isShort(url) {
            if let id = bvid(url) { return VideoKey(id: id, part: part) }
            if let aid = av.first(url)?.groups.first.flatMap(Int.init) {
                return VideoKey(id: "av\(aid)", part: part)
            }
        }
        return VideoKey(id: url, part: part)
    }

    func resolveShortUrl(_ input: String) async throws -> String {
        let url = Self.normalizeInputUrl(input)
        guard Self.isShort(url) else { return url }
        let response = await http.get(url: Util.httpsUrl(url), headers: Self.headers(), timeout: 15)
        try Task.checkCancellation()
        if response.error != nil { throw BiliError.network("短链接解析失败，请检查网络后重试") }
        return response.finalUrl
    }

    func fetchInfo(_ input: String) async throws -> VideoDetails {
        try await fetchDetails(try await fetchVideoInfo(input))
    }

    /// 只读取视频元信息（不请求字幕），供输入预览等不需要字幕的场景使用。
    func fetchVideoInfo(_ input: String) async throws -> VideoInfo {
        let resolved = try await resolveShortUrl(input)
        let bv = Self.bvid(resolved) ?? Self.bvid(input)
        let aid = Self.av.first(resolved)?.groups.first.flatMap(Int.init) ?? 0
        guard bv != nil || aid > 0 else { throw BiliError.badInput("无法识别 BV 号或视频链接") }
        await ensureGuest()
        let id = bv.map { "bvid=" + $0 } ?? "aid=\(aid)"
        let data = try await get("web-interface/view?" + id, as: ViewData.self).requireData("获取视频信息")
        let part = Self.page.first(input) ?? Self.page.first(resolved)
        let pages = data.pages ?? []
        let index = min(max(1, part?.groups.first.flatMap(Int.init) ?? 1), max(pages.count, 1)) - 1
        let page = pages.isEmpty ? nil : pages[index]
        let cid = page?.cid ?? data.cid ?? 0
        guard cid > 0, let bvid = data.bvid ?? bv, Self.bvid(bvid) == bvid else {
            throw BiliError.decode("视频缺少有效的 BV 号或分 P 信息")
        }
        return VideoInfo(bvid: bvid, aid: data.aid ?? aid, cid: cid, title: data.title ?? "未命名视频",
                         desc: data.desc ?? "", owner: data.owner?.name ?? "", cover: Util.httpsUrl(data.pic),
                         duration: page?.duration ?? data.duration ?? 0, tname: data.tname ?? "",
                         webpageUrl: Self.video + bvid + (index > 0 ? "?p=\(index + 1)" : ""))
    }

    func fetchDetails(_ info: VideoInfo) async throws -> VideoDetails {
        let subtitle = try await fetchSubtitle(info)
        try Task.checkCancellation()
        return VideoDetails(info: info, transcript: subtitle)
    }

    static func chooseSubtitle(_ subtitles: [SubtitleItem]) -> SubtitleItem? {
        func rank(_ item: SubtitleItem) -> Int {
            let language = item.lan?.lowercased() ?? ""
            if language == "ai-zh" { return 1 }
            guard language.hasPrefix("zh") else { return 3 }
            switch item.aiType {
            case 0, nil: return 0
            case 1: return 1
            default: return 2
            }
        }
        return subtitles.filter { !($0.subtitleUrl ?? "").isEmpty }.min { rank($0) < rank($1) }
    }

    private func fetchSubtitle(_ info: VideoInfo) async throws -> Transcript? {
        let signed = try await query(["bvid": info.bvid, "cid": String(info.cid)])
        let response = try await get("player/wbi/v2?" + signed, referer: info.webpageUrl, as: PlayerV2Data.self)
        // -101：未登录或登录态失效（cookie 可能已过期但仍留存）。按无字幕处理，继续走本地的语音转写。
        if response.code == -101 { return nil }
        let player = try response.requireData("获取字幕列表")
        guard let item = Self.chooseSubtitle(player.subtitle?.subtitles ?? []) else { return nil }
        let url = Util.httpsUrl(item.subtitleUrl)
        guard url.hasPrefix("https://") else { throw BiliError.decode("字幕链接无效，请重试") }
        let json = try await http.getApiJson(url, headers: Self.headers(referer: info.webpageUrl), timeout: 15)
        guard let lines = try BiliJSON.decode(SubtitleBody.self, from: json).body else {
            throw BiliError.decode("未收到有效的字幕内容，请重试")
        }
        let segments = lines.compactMap { line -> Transcript.Segment? in
            let value = (line.content ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if value.isEmpty { return nil }
            return .init(start: line.from ?? 0, end: line.to ?? 0, text: value)
        }
        guard !segments.isEmpty else { return nil }
        let language = item.lan ?? "zh"
        return Transcript(language: language, fullText: segments.map(\.text).joined(separator: " "),
                          segments: segments, raw: .init(source: "bilibili_subtitle", lan: language, aiType: item.aiType ?? 0))
    }

    func fetchPlayurl(_ info: VideoInfo, fnval: Int, qn: Int) async throws -> PlayurlData {
        let signed = try await query(["bvid": info.bvid, "cid": String(info.cid),
                                      "qn": String(qn), "fnval": String(fnval), "fourk": "1"])
        return try await get("player/wbi/playurl?" + signed, referer: info.webpageUrl, as: PlayurlData.self)
            .requireData("获取播放地址")
    }

    func cachedLoginState() async -> LoginState { await cookies.cachedLogin() }

    func fetchLoginState() async -> LoginState {
        guard await cookies.hasValue("SESSDATA") else { return .init() }
        do {
            let user = try await nav()
            guard user.isLogin == true, let mid = user.mid, mid > 0 else { return .init() }
            let name = user.uname ?? "已登录"
            await cookies.updateName(name)
            return LoginState(loggedIn: true, uname: name, mid: Int64(mid))
        } catch {
            return LoginState(error: error.localizedDescription)
        }
    }

    func logout() async throws { try await cookies.logout() }

    func favFolders() async -> FavFoldersResult {
        let user = await fetchLoginState()
        var result = FavFoldersResult(loggedIn: user.loggedIn, uname: user.uname, mid: user.mid, error: user.error)
        guard user.loggedIn else { return result }
        do {
            let path = "v3/fav/folder/created/list-all?up_mid=\(user.mid)&type=2&web_location=333.1387"
            let data = try await get(path, referer: "https://space.bilibili.com/\(user.mid)/favlist",
                                     as: FavFoldersData.self).requireData("获取收藏夹")
            result.folders = (data.list ?? []).map {
                FavFolder(id: $0.id, fid: $0.fid ?? 0, title: $0.title ?? "未命名收藏夹",
                          mediaCount: $0.mediaCount ?? 0, cover: Util.httpsUrl($0.cover), intro: $0.intro ?? "",
                          isDefault: (($0.attr ?? 0) & 2) == 0)
            }
        } catch { result.error = error.localizedDescription }
        return result
    }

    func favVideos(mediaID: Int64, page: Int) async -> FavVideosResult {
        do {
            let path = "v3/fav/resource/list?media_id=\(mediaID)&ps=20&pn=\(max(1, page))&platform=web&type=0&tid=0&order=mtime"
            let data = try await get(path, as: FavListData.self).requireData("获取收藏夹内容")
            let videos = (data.medias ?? []).compactMap { item -> FavVideo? in
                let id = [item.bvid, item.bvId].compactMap { $0 }.first { !$0.isEmpty }
                guard let id, (item.attr ?? 0) == 0 else { return nil }
                return FavVideo(bvid: id, title: item.title ?? id, cover: Util.httpsUrl(item.cover),
                                duration: item.duration ?? 0, aid: item.id ?? 0, upper: item.upper?.name ?? "")
            }
            return FavVideosResult(videos: videos, hasMore: data.hasMore ?? false)
        } catch { return FavVideosResult(error: error.localizedDescription) }
    }
}

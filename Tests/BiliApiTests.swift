import Foundation
import Synchronization
import XCTest
@testable import BiliNote

private final class BiliFixture: URLProtocol, @unchecked Sendable {
    struct Response: Sendable {
        let path: String
        let json: String
        init(_ path: String, _ json: String) { self.path = path; self.json = json }
    }

    static let steps = Mutex<[Response]>([])
    static let requests = Mutex<[URLRequest]>([])
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        Self.requests.withLock { $0.append(request) }
        let next = Self.steps.withLock { $0.isEmpty ? nil : $0.removeFirst() }
        guard let url = request.url, let next, next.path == url.path else {
            XCTFail("请求路径或请求次数异常 \(request.url?.path ?? "")")
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        if next.json == "offline" {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(next.json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor
final class BiliApiTests: XCTestCase {
    private func mock(_ steps: [BiliFixture.Response], loggedIn: Bool = true) -> BiliApi {
        BiliFixture.steps.withLock { $0 = steps }
        BiliFixture.requests.withLock { $0 = [] }
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [BiliFixture.self]
        var cookies = ["buvid3": "visitor"]
        if loggedIn { cookies["SESSDATA"] = "test" }
        return BiliApi(http: HttpKit(session: URLSession(configuration: c), retryDelay: .zero),
                       cookies: CookieStore(temporary: cookies))
    }

    func testWBIAndFormEncoding() throws {
        let key = try WBISigner.mixinKey(img: "7cd084941338484aae1ad9425b84077c", sub: "4932caff0ff746eab6f01bf08b70ac45")
        XCTAssertEqual(key, "ea1db124af3c7062474693fa704f4ff8")
        let query = WBISigner.buildQuery(["bvid":"BV1GJ411x7h7", "cid":"123456789", "qn":"64", "fnval":"16",
                                          "fourk":"1", "foo":"a b!c(d)*e"], wts: 1700000000, key: key)
        XCTAssertEqual(query, "bvid=BV1GJ411x7h7&cid=123456789&fnval=16&foo=a%20bcde&fourk=1&qn=64&wts=1700000000&w_rid=b399a0f7b107da62babff7746ff43d2f")
        XCTAssertThrowsError(try WBISigner.mixinKey(img: "short", sub: "invalid"))
        XCTAssertEqual(FormEncode.javaEncode("空 格*+~%2A"), "%E7%A9%BA+%E6%A0%BC*%2B%7E%252A")
        XCTAssertEqual(Util.md5Hex("abc"), "900150983cd24fb0d6963f7d28e17f72")
        XCTAssertEqual(Util.md5Hex(""), "d41d8cd98f00b204e9800998ecf8427e")
    }

    func testQueueDeduplicatesLinksPerPartAndAllowsRegeneration() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let engine = TaskEngine(root: folder) { _, _, _ in }
        let bv = "BV1GJ411x7h7", url = BiliApi.video + bv
        let ids = try await engine.enqueue([bv, url + "/", url + "/?spm_id_from=abc", url + "?p=1",
                                            url + "?p=2", bv + "?p=02", "BV1GJ411X7h7",
                                            "av123", BiliApi.video + "AV123/?t=3"], options: .init())
        XCTAssertEqual(ids.count, 4)
        let duplicates = try await engine.enqueue([url + "/?t=3&p=2", bv, "av123"], options: .init())
        XCTAssertTrue(duplicates.isEmpty)
        await engine.schedule(Set(ids))
        await engine.drain()
        let regenerated = try await engine.enqueue([bv], options: .init())
        XCTAssertEqual(regenerated.count, 1)
    }

    func testNormalize() {
        let video = "https://www.bilibili.com/video/"
        for (input, output) in [
            ("  BV1GJ411x7h7  ", video + "BV1GJ411x7h7"),
            ("分P BV1GJ411x7h7?p=3", video + "BV1GJ411x7h7?p=3"),
            ("【分享】https://b23.tv/abc123】。", "https://b23.tv/abc123"),
            ("AV234", video + "av234"), ("分享 av234?p=5", video + "av234?p=5"),
            ("（https://www.bilibili.com/video/av1?a=1&p=2）", video + "av1?a=1&p=2"),
            ("  无法识别  ", "无法识别"), ("", "")
        ] { XCTAssertEqual(BiliApi.normalizeInputUrl(input), output) }
        XCTAssertFalse(BiliApi.isShort("https://b23.tv.example.com/abc"))
        XCTAssertFalse(BiliApi.accepts("BV1GJ411x7h71"))
        XCTAssertFalse(BiliApi.accepts("   "))
    }

    private let view = BiliFixture.Response("/x/web-interface/view",
        #"{"code":0,"data":{"bvid":"BV1GJ411x7h7","cid":10,"duration":30}}"#)
    private let guestNav = BiliFixture.Response("/x/web-interface/nav",
        #"{"code":-101,"data":{"wbi_img":{"img_url":"https://i/aabbccdd11223344aabbccdd11223344.png","sub_url":"https://i/aabbccdd11223344aabbccdd11223344.png"}}}"#)
    private let subtitles = BiliFixture.Response("/x/player/wbi/v2",
        #"{"code":0,"data":{"subtitle":{"subtitles":[{"lan":"zh","subtitle_url":"//cdn/zh"}]}}}"#)

    func testSubtitleFailureDoesNotStartASROrCacheMissingSubtitle() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let job = NoteJob(input: "BV1GJ411x7h7", options: .init())
        let api = mock([view, guestNav, subtitles, .init("/zh", "offline"), .init("/zh", "offline"), .init("/zh", "offline")])
        do {
            try await NotePipeline(job: job, folder: folder, api: api) { _, _, _, _ in }.process()
            XCTFail("字幕下载失败应允许重试")
        } catch BiliError.network { }
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appending(path: "details.json").path))
        XCTAssertEqual(BiliFixture.requests.withLock { $0.last?.url?.path }, "/zh")

        let failure = mock([view, guestNav, .init("/x/player/wbi/v2", #"{"code":-500,"message":"服务繁忙"}"#)])
        do { _ = try await failure.fetchInfo(job.input); XCTFail("字幕列表请求异常应保留错误") }
        catch BiliError.api(let code, _) { XCTAssertEqual(code, -500) }
    }

    func testGuestWithoutSubtitlesCanStillRequestAudio() async throws {
        for response in [#"{"code":0,"data":{"subtitle":{"subtitles":[]}}}"#, #"{"code":-101}"#] {
            let api = mock([view, guestNav, .init("/x/player/wbi/v2", response),
                            .init("/x/player/wbi/playurl", #"{"code":-404,"message":"测试停止"}"#)], loggedIn: false)
            let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let job = NoteJob(input: "BV1GJ411x7h7", options: .init())
            do {
                try await NotePipeline(job: job, folder: folder, api: api) { _, _, _, _ in }.process()
                XCTFail("应尝试获取音轨")
            } catch BiliError.api(let code, _) { XCTAssertEqual(code, -404) }
            XCTAssertEqual(BiliFixture.requests.withLock { $0.last?.url?.path }, "/x/player/wbi/playurl")
        }
    }

    func testExpiredSessionTreatsSubtitleAsMissingAndStillTriesAudio() async throws {
        // SESSDATA 仍保存在本地但已过期：字幕接口返回 -101 不能中断任务，应按无字幕继续尝试音轨。
        let api = mock([view, guestNav, .init("/x/player/wbi/v2", #"{"code":-101}"#),
                        .init("/x/player/wbi/playurl", #"{"code":-404,"message":"测试停止"}"#)], loggedIn: true)
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            try await NotePipeline(job: NoteJob(input: "BV1GJ411x7h7", options: .init()), folder: folder, api: api) { _, _, _, _ in }.process()
            XCTFail("应尝试获取音轨")
        } catch BiliError.api(let code, _) { XCTAssertEqual(code, -404) }
        XCTAssertEqual(BiliFixture.requests.withLock { $0.last?.url?.path }, "/x/player/wbi/playurl")
    }

    func testPreviewMetadataDoesNotDependOnSubtitleEndpoint() async throws {
        // 输入预览只需要视频元信息：字幕接口失败（如风控）不应让预览卡片消失。
        let api = mock([view])
        let info = try await api.fetchVideoInfo("BV1GJ411x7h7")
        XCTAssertEqual(info.bvid, "BV1GJ411x7h7")
        XCTAssertEqual(info.cid, 10)
        XCTAssertEqual(BiliFixture.requests.withLock { $0.map(\.url?.path) }, ["/x/web-interface/view"])
    }

    func testRetryChecksLegacyMissingSubtitleOnceForOriginalCID() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var options = NoteOptions()
        options.provider = LLMProvider(baseURL: "https://model.invalid/v1", model: "offline")
        let job = NoteJob(input: "av3?p=2", options: options)
        let info = VideoInfo(bvid: "BV1GJ411x7h7", aid: 3, cid: 42, title: "样片", desc: "", owner: "",
                             cover: "", duration: 10, tname: "", webpageUrl: BiliApi.video + "BV1GJ411x7h7?p=2")
        let path = folder.appending(path: "details.json")
        let legacy = VideoDetails(info: info, transcript: nil, subtitleChecked: nil)
        try JSONEncoder().encode(legacy).write(to: path)
        let api = mock([guestNav, subtitles, .init("/zh", #"{"body":[{"from":0,"to":4,"content":"字幕已恢复"}]}"#)])
        let client = LLMClient(provider: options.provider, apiKey: { "testing" }, send: { request in
            let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Data(#"{"choices":[{"message":{"content":"示例笔记"}}]}"#.utf8), response)
        })
        try await NotePipeline(job: job, folder: folder, api: api, client: client) { _, _, _, _ in }.process()
        let cached = try JSONDecoder().decode(VideoDetails.self, from: Data(contentsOf: path))
        XCTAssertEqual(cached.transcript?.fullText, "字幕已恢复")
        XCTAssertEqual(cached.subtitleChecked, true)
        let requests = BiliFixture.requests.withLock { $0 }
        XCTAssertEqual(requests.count, 3)
        XCTAssertTrue(requests.contains { $0.url?.query?.contains("cid=42") == true })
    }

    func testViewSubtitleAndCache() async throws {
        let api = mock([
            .init("/x/web-interface/view", #"{"code":0,"data":{"bvid":"BV1GJ411x7h7","cid":10,"duration":80,"pages":[{"cid":10},{"cid":20,"duration":23}]}}"#),
            .init("/x/web-interface/nav", #"{"code":-101,"data":{"wbi_img":{"img_url":"https://i/aabbccdd11223344aabbccdd11223344.png","sub_url":"https://i/aabbccdd11223344aabbccdd11223344.png"}}}"#),
            .init("/x/player/wbi/v2", #"{"code":0,"data":{"subtitle":{"subtitles":[{"lan":"en","subtitle_url":"//cdn/en"},{"lan":"ai-zh","subtitle_url":"//cdn/ai"},{"lan":"zh-Hans","ai_type":0,"subtitle_url":"//cdn/zh"}]}}}"#),
            .init("/zh", #"{"body":[{"from":0.2,"to":2,"content":"  你好 "},{"content":"  "},{"from":3,"content":"世界"}]}"#),
            .init("/x/player/wbi/playurl", #"{"code":0,"data":{"dash":{"audio":[{"base_url":"https://audio","backup_url":["https://backup"]}]}}}"#)
        ])
        let result = try await api.fetchInfo("av123?p=99")
        XCTAssertEqual(result.info.cid, 20)
        XCTAssertEqual(result.info.duration, 23)
        XCTAssertEqual(result.info.webpageUrl, BiliApi.video + "BV1GJ411x7h7?p=2")
        XCTAssertEqual(result.transcript?.fullText, "你好 世界")
        XCTAssertEqual(result.transcript?.segments.first?.start, 0.2)
        let play = try await api.fetchPlayurl(result.info, fnval: 16, qn: 64)
        XCTAssertEqual(play.dash?.audio?.first?.backupUrl, ["https://backup"])
        let requests = BiliFixture.requests.withLock { $0 }
        XCTAssertEqual(requests.count, 5)
        XCTAssertEqual(requests.first?.url?.query, "aid=123")
        XCTAssertNil(requests.first { $0.url?.host == "cdn" }?.value(forHTTPHeaderField: "Cookie"))
        XCTAssertTrue(requests.last?.url?.query?.contains("w_rid=") == true)
    }

    func testFolderPaginationAndLogout() async throws {
        let api = mock([
            .init("/x/web-interface/nav", #"{"code":0,"data":{"isLogin":true,"mid":8,"uname":"测试"}}"#),
            .init("/x/v3/fav/folder/created/list-all", #"{"code":0,"data":{"list":[{"attr":0,"id":9,"media_count":918},{"attr":2,"id":77}]}}"#),
            .init("/x/v3/fav/resource/list", #"{"code":0,"data":{"medias":[{"bv_id":"ok","attr":0},{"bvid":"bad","attr":1}],"has_more":true}}"#),
            .init("/x/v3/fav/resource/list", #"{"code":0,"data":{"medias":[],"has_more":false}}"#)
        ])
        let result = await api.favFolders()
        XCTAssertTrue(result.loggedIn)
        XCTAssertEqual(result.folders.map(\.isDefault), [true, false])
        XCTAssertEqual(result.folders.first?.mediaCount, 918)
        let page = await api.favVideos(mediaID: 9, page: 0)
        XCTAssertEqual(page.videos.map(\.bvid), ["ok"])
        XCTAssertTrue(page.hasMore)
        let last = await api.favVideos(mediaID: 9, page: 2)
        XCTAssertFalse(last.hasMore)
        XCTAssertTrue(BiliFixture.requests.withLock { $0.last?.url?.query?.contains("ps=20&pn=2") } == true)
        try await api.logout()
        let guest = await api.favFolders()
        XCTAssertFalse(guest.loggedIn)
        XCTAssertNil(guest.error)
    }

    func testRetriesAndErrorMessages() async {
        let path = "/x/web-interface/nav"
        let failed = mock([.init(path, ""), .init(path, "offline"), .init(path, "bad")])
        let result = await failed.favFolders()
        XCTAssertEqual(result.error, "网络开小差了，请稍后重试")
        XCTAssertEqual(BiliFixture.requests.withLock { $0.count }, 3)
        let view = "/x/web-interface/view"
        let recovered = mock([.init(view, ""), .init(view, "offline"), .init(view, #"{"code":-404,"data":[],"message":"啥都木有"}"#)])
        do { _ = try await recovered.fetchInfo("BV1A1zCzSEg4"); XCTFail("应报错") }
        catch { XCTAssertEqual(error.localizedDescription, "获取视频信息失败：啥都木有") }
    }

    func testLoginStatesAndCookieBoundaries() async throws {
        for (code, state) in [(86101, QrPollState.notScanned), (86090, .scanned), (86038, .expired), (0, .success)] {
            XCTAssertEqual(BiliLoginService.state(.init(code: code, message: nil, url: nil)), state)
        }
        let cookies = CookieStore(temporary: [:])
        func value(_ domain: String) -> HTTPCookie {
            HTTPCookie(properties: [.domain: domain, .name: "SESSDATA", .value: "a=b", .path: "/"])!
        }
        do { try await cookies.merge(httpCookies: [value("notbilibili.com")], login: true); XCTFail() }
        catch { XCTAssertTrue(error is BiliError) }
        try await cookies.merge(httpCookies: [value(".bilibili.com")], login: false)
        let guest = await cookies.cookieString()
        XCTAssertTrue(guest.isEmpty)
        try await cookies.merge(httpCookies: [value(".bilibili.com")], login: true)
        let user = await cookies.cookieString()
        XCTAssertEqual(CookieStore.parse(user)["SESSDATA"], "a=b")
    }

    func testPublicMetadata() async throws {
        let api = BiliApi(cookies: CookieStore(temporary: [:]))
        do {
            let key = try await api.signer.key { try await api.nav() }
            XCTAssertEqual(key.count, 32)
            let info = try await api.fetchInfo("BV1GJ411x7h7").info
            XCTAssertFalse(info.title.isEmpty)
            XCTAssertGreaterThan(info.cid, 0)
            XCTAssertGreaterThan(info.duration, 0)
            let audio = try await api.fetchPlayurl(info, fnval: 16, qn: 64)
            let video = try await api.fetchPlayurl(info, fnval: 1, qn: 16)
            XCTAssertFalse(audio.dash?.audio?.isEmpty ?? true)
            XCTAssertFalse(video.durl?.isEmpty ?? true)
            let folders = await api.favFolders()
            XCTAssertFalse(folders.loggedIn)
        } catch BiliError.network(let message) {
            throw XCTSkip("公开接口不可达，\(message)")
        }
    }
}

import Foundation
import Synchronization
import XCTest
@testable import BiliNote

/// 模拟有 918 条收藏的文件夹，第 2 页第一次返回业务错误，不访问真实账号。
private final class FavoritesFixture: URLProtocol, @unchecked Sendable {
    static let failPageTwo = Mutex(true)
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, url.path == "/x/v3/fav/resource/list",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let value = items.first(where: { $0.name == "pn" })?.value,
              let page = Int(value), (1...46).contains(page),
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let range = ((page - 1) * 20)..<min(918, page * 20)
        let videos: [[String: Any]] = range.map { index in
            ["title": "星系\(index)", "bvid": "BV\(index)", "upper": ["name": "UP-\(index)"]]
        }
        let fail = page == 2 && Self.failPageTwo.withLock { pending in
            defer { pending = false }
            return pending
        }
        let payload: [String: Any] = fail
            ? ["code": -1, "message": "稍后重试"]
            : ["code": 0, "data": ["medias": videos, "has_more": page < 46]]
        do {
            let data = try JSONSerialization.data(withJSONObject: payload)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
}

@MainActor
final class FavoritesTests: XCTestCase {
    func testPagingRetrySearchAndRefresh() async {
        FavoritesFixture.failPageTwo.withLock { $0 = true }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FavoritesFixture.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let api = BiliApi(http: HttpKit(session: session, retryDelay: .zero), cookies: CookieStore(temporary: [:]))
        let model = FavoriteVideos()
        await model.load(7, page: 1, api: api)
        XCTAssertEqual(model.videos.count, 20)
        XCTAssertTrue(model.hasMore)
        XCTAssertNil(model.error)

        await model.load(7, page: 2, api: api)
        XCTAssertEqual(model.videos.count, 20)
        XCTAssertEqual(model.page, 1)
        XCTAssertEqual(model.failedPage, 2)
        XCTAssertNotNil(model.error)

        await model.load(7, page: 2, api: api)
        XCTAssertEqual(model.videos.count, 40)
        XCTAssertEqual(model.page, 2)
        XCTAssertNil(model.failedPage)
        XCTAssertNil(model.error)
        await model.load(7, page: 2, api: api)
        XCTAssertEqual(model.videos.count, 40)

        for page in 3...46 { await model.load(7, page: page, api: api) }
        XCTAssertEqual(model.videos.count, 918)
        XCTAssertFalse(model.hasMore)
        XCTAssertEqual(model.visible(query: "up-916", excluding: []).map(\.bvid), ["BV916"])
        XCTAssertEqual(model.visible(query: "星系", excluding: ["BV916", "BV917"]).count, 916)

        await model.load(7, page: 1, api: api)
        XCTAssertEqual(model.videos.count, 20)
        XCTAssertTrue(model.hasMore)
    }
}

import Foundation
import Synchronization
import XCTest
@testable import BiliNote

@MainActor
final class BiliDownloadTests: XCTestCase {
    func testQualityAndStreamScoring() throws {
        XCTAssertEqual([600, 601, 1800, 1801].map(BiliDownload.quality), [64, 32, 32, 16])
        let json = #"{"dash":{"audio":[{"codecs":"other","bandwidth":1000000},{"codecs":"mp4a.40.2","base_url":"a","bandwidth":64},{"codecs":"mp4a","baseUrl":"b","bandwidth":128,"backupUrl":["c","d"]}]}}"#
        let data = try BiliJSON.decode(PlayurlData.self, from: Data(json.utf8))
        XCTAssertEqual(try BiliDownload.audioSources(data), ["b", "c", "d"])
        XCTAssertThrowsError(try BiliDownload.audioSources(.init(dash: .init(video: nil, audio: []), durl: nil))) {
            guard case BiliError.noAudio = $0 else { return XCTFail("未区分无音轨和网络错误") }
        }
    }

    func testBackupAfterShortAndFailedTransfer() async throws {
        let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let target = dir.appending(path: "audio.m4a")
        let calls = Mutex<[String]>([])
        let downloader = BiliDownload { request, target, progress in
            let url = try XCTUnwrap(request.url)
            XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
            XCTAssertEqual(url.scheme, "https")
            calls.withLock { $0.append(url.path) }
            let part = dir.appending(path: "download")
            let http = HTTPURLResponse(url: url, statusCode: url.path == "/b" ? 403 : 200,
                                       httpVersion: nil, headerFields: [:])
            try Data(repeating: 7, count: url.path == "/a" ? 999 : 12000).write(to: part)
            try MediaTransfers.accept(part, response: http, target: target)
            progress(1)
        }
        try await downloader.fetch(["//cdn/a", "http://cdn/b", "https://cdn/c", "https://cdn/d"],
                                   referer: BiliApi.home, to: target) { _ in }
        XCTAssertEqual(calls.withLock { $0 }, ["/a", "/b", "/c"])
        XCTAssertEqual(try Data(contentsOf: target).count, 12000)
    }
}

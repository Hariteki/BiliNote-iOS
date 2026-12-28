import XCTest
@testable import BiliNote

@MainActor
final class FavoriteVideosTests: XCTestCase {
    private func job(_ bvid: String, stage: NoteStage, fraction: Double = 0,
                     withInfo: Bool = true, created: TimeInterval = 0) -> NoteJob {
        var job = NoteJob(input: "https://www.bilibili.com/video/\(bvid)", options: NoteOptions())
        job.created = Date(timeIntervalSince1970: 1_700_000_000 + created)
        job.stage = stage
        job.fraction = fraction
        if withInfo {
            job.info = VideoInfo(bvid: bvid, aid: 1, cid: 1, title: "样例标题", desc: "", owner: "UP 主",
                                 cover: "", duration: 60, tname: "科普", webpageUrl: "")
        }
        return job
    }

    func testResolveThreeStates() {
        // 运行中：accent 环 + 阶段短标签 + 百分比，不可选
        let active = job("BV1A", stage: .transcribing, fraction: 0.42)
        let running = FavRowState.resolve(bvid: "BV1A", jobs: [active], processed: [])
        XCTAssertEqual(running?.tone, .accent)
        XCTAssertEqual(running?.symbol, NoteStage.transcribing.symbol)
        XCTAssertEqual(running?.text, "转写中 42%")
        XCTAssertEqual(running?.running, true)
        XCTAssertEqual(running?.fraction, 0.42)
        XCTAssertEqual(running?.selectable, false)

        // 尚未解析出 info 的排队任务，仅凭 input 里的 BV 号也能匹配
        let early = job("BV1B", stage: .queued, withInfo: false)
        let queued = FavRowState.resolve(bvid: "BV1B", jobs: [early], processed: [])
        XCTAssertEqual(queued?.text, "排队中")
        XCTAssertEqual(queued?.tone, .accent)
        XCTAssertEqual(queued?.selectable, false)

        // 失败：danger，可选（重试）
        let failed = FavRowState.resolve(bvid: "BV1C", jobs: [job("BV1C", stage: .failed)], processed: [])
        XCTAssertEqual(failed?.tone, .danger)
        XCTAssertEqual(failed?.text, "生成失败")
        XCTAssertEqual(failed?.selectable, true)

        // 已处理：success，不可选
        let done = FavRowState.resolve(bvid: "BV1D", jobs: [job("BV1D", stage: .failed)], processed: ["BV1D"])
        XCTAssertEqual(done?.tone, .success)
        XCTAssertEqual(done?.text, "已处理")
        XCTAssertEqual(done?.selectable, false)

        // 无任务且未处理：普通可选行
        XCTAssertNil(FavRowState.resolve(bvid: "BV1E", jobs: [], processed: []))
    }

    func testInFlightBeatsStaleFailedAndProcessed() {
        let older = job("BV1X", stage: .failed, created: 1)
        let newer = job("BV1X", stage: .saving, fraction: 0.9, created: 2)
        let state = FavRowState.resolve(bvid: "BV1X", jobs: [older, newer], processed: ["BV1X"])
        XCTAssertEqual(state?.running, true)
        XCTAssertEqual(state?.text, "保存中 90%")
        XCTAssertEqual(state?.selectable, false)
    }

    func testPausedShowsFractionWithoutRunningRing() {
        let paused = job("BV1P", stage: .systemPaused, fraction: 0.35)
        let state = FavRowState.resolve(bvid: "BV1P", jobs: [paused], processed: [])
        XCTAssertEqual(state?.tone, .warn)
        XCTAssertEqual(state?.text, "已暂停")
        XCTAssertEqual(state?.fraction, 0.35)
        XCTAssertEqual(state?.running, false)
        XCTAssertEqual(state?.selectable, false)
    }

    func testVisibleFilterAndPreview() {
        let videos = [
            FavVideo(bvid: "BV1A", title: "潮汐观察", cover: "", duration: 100, aid: 1, upper: "自然观察课"),
            FavVideo(bvid: "BV1B", title: "星空延时", cover: "", duration: 200, aid: 2, upper: "夜空摄影师"),
        ]
        let model = FavoriteVideos()
        model.applyPreview(videos)
        XCTAssertEqual(model.videos.count, 2)
        XCTAssertEqual(model.page, 1)
        XCTAssertFalse(model.hasMore)
        XCTAssertEqual(model.visible(query: "潮汐", excluding: []).map(\.bvid), ["BV1A"])
        XCTAssertEqual(model.visible(query: "夜空", excluding: []).map(\.bvid), ["BV1B"])
        XCTAssertEqual(model.visible(query: "", excluding: ["BV1A"]).map(\.bvid), ["BV1B"])
    }
}

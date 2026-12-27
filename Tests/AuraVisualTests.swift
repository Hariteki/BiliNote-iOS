import XCTest
@testable import BiliNote

/// 视觉化状态机与缓存规格的纯逻辑测试（v2.2 Phase A）。
final class AuraVisualTests: XCTestCase {
    private func job(stage: NoteStage, done: [NoteStage]?) -> NoteJob {
        var job = NoteJob(input: "BV1GJ411x7h7", options: NoteOptions())
        job.stage = stage
        job.doneStages = done
        return job
    }

    func testStepStatesDistinguishSkippedFromDone() {
        // 字幕路径：解析 → 生成（媒体与转写都跳过）
        let summarizing = job(stage: .summarizing, done: [.parsing, .summarizing])
        XCTAssertEqual(JobVisuals.stepStates(for: summarizing), [.done, .skipped, .skipped, .active, .pending])

        // 失败停在生成步；转写被跳过；保存未到
        let failed = job(stage: .failed, done: [.parsing, .downloading, .summarizing])
        XCTAssertEqual(JobVisuals.stepStates(for: failed), [.done, .done, .skipped, .failed, .pending])

        // 全部完成时仍然保留「跳过」标记
        let success = job(stage: .success, done: [.parsing, .downloading, .summarizing, .saving])
        XCTAssertEqual(JobVisuals.stepStates(for: success), [.done, .done, .skipped, .done, .done])

        // 转写中暂停：当前步显示暂停，其后未到
        let paused = job(stage: .paused, done: [.parsing, .downloading, .transcribing])
        XCTAssertEqual(JobVisuals.stepStates(for: paused), [.done, .done, .paused, .pending, .pending])

        // 还没开始：全部未到
        let pending = job(stage: .pending, done: nil)
        XCTAssertEqual(JobVisuals.stepStates(for: pending), [.pending, .pending, .pending, .pending, .pending])
    }

    func testStepStatesFallbackForLegacyJobs() {
        // 旧 task.json 没有 doneStages：已越过的步骤按已完成显示，不误标跳过
        let legacy = job(stage: .summarizing, done: nil)
        XCTAssertEqual(JobVisuals.stepStates(for: legacy), [.done, .done, .done, .active, .pending])
        let legacySuccess = job(stage: .success, done: nil)
        XCTAssertEqual(JobVisuals.stepStates(for: legacySuccess), [.done, .done, .done, .done, .done])
    }

    func testStageVisualCoding() {
        // 11 个阶段的短标签与符号互不缺失；颜色不单独承载信息（失败/系统暂停有独立符号与色调）
        let stages: [NoteStage] = [.pending, .queued, .parsing, .downloading, .transcribing,
                                   .summarizing, .saving, .success, .failed, .paused, .systemPaused]
        for stage in stages {
            XCTAssertFalse(stage.shortLabel.isEmpty)
            XCTAssertFalse(stage.symbol.isEmpty)
        }
        XCTAssertEqual(NoteStage.systemPaused.shortLabel, "系统已暂停")
        XCTAssertEqual(NoteStage.failed.tone, .danger)
        XCTAssertEqual(NoteStage.systemPaused.tone, .warn)
        XCTAssertEqual(NoteStage.transcribing.tone, .accent)
        XCTAssertEqual(NoteStage.paused.tone, .neutral)
        XCTAssertEqual(NoteStage.success.tone, .success)
        // 形状类互斥：失败三角、成功圆勾、暂停圆、进行中环、待开始虚线圈
        XCTAssertNotEqual(NoteStage.failed.symbol, NoteStage.success.symbol)
        XCTAssertNotEqual(NoteStage.paused.symbol, NoteStage.pending.symbol)
    }

    func testStyleCatalogCoversAllStyles() {
        XCTAssertEqual(StyleCatalog.all.count, 9)
        XCTAssertEqual(StyleCatalog.name(for: "minimal"), "精简")
        XCTAssertEqual(StyleCatalog.name(for: "meeting_minutes"), "会议纪要")
        XCTAssertEqual(StyleCatalog.name(for: "unknown"), "unknown")
    }

    @MainActor
    func testAddAndStartKeepsPendingWhenUnconfigured() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = TaskEngine(root: root) { _, _, report in
            await report(.saving, 0.96, "正在保存", nil)
        }
        let library = NoteLibrary(engine: engine)
        var options = NoteOptions()
        options.provider = LLMProvider(baseURL: "https://example.invalid/v1", model: "demo-model")
        XCTAssertFalse(options.provider.hasAPIKey)

        let outcome = await library.addAndStart(["BV1GJ411x7h7"], options: options)
        XCTAssertEqual(outcome, .waitingForConfiguration)
        let jobs = await engine.snapshot()
        XCTAssertEqual(jobs.count, 1)
        XCTAssertEqual(jobs.first?.stage, .pending)
        XCTAssertEqual(jobs.first?.doneStages, nil)

        // 重复入队：不再新增任务，并给出原因
        let duplicate = await library.addAndStart(["BV1GJ411x7h7"], options: options)
        XCTAssertEqual(duplicate, .failed)
        XCTAssertEqual(library.problem, "视频已在识别队列中")
    }

    func testThumbnailMaxPixelCachesSeparately() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AuraCoverFixture.self]
        let session = URLSession(configuration: config)
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = NoteCache(root: root)
        let address = "https://example.invalid/cover.jpg"

        let hero = try await cache.thumbnail(address, maxPixel: 720, session: session)
        XCTAssertEqual(hero?.size.width, 720)
        let rows = try await cache.thumbnail(address, session: session)
        XCTAssertEqual(rows?.size.width, 360)
        // 行尺寸沿用旧缓存文件名，头图独立缓存：两份文件都在
        let files = try FileManager.default.contentsOfDirectory(at: root.appending(path: "BiliNote"), includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 2)
        XCTAssertTrue(files.contains { $0.lastPathComponent.hasSuffix("-720.jpg") })
        session.invalidateAndCancel()
    }
}

private final class AuraCoverFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 1600, height: 900)).image {
            UIColor.systemIndigo.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 1600, height: 900))
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200,
                            httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: image.jpegData(compressionQuality: 0.8)!)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

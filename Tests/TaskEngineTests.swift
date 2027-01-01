import Foundation
import Synchronization
import XCTest
@testable import BiliNote

final class TaskEngineTests: XCTestCase, @unchecked Sendable {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: folder.path) {
            try FileManager.default.removeItem(at: folder)
        }
    }

    private func waitFor(_ engine: TaskEngine, _ stage: NoteStage) async throws {
        for _ in 0..<300 {
            if await engine.snapshot().first?.stage == stage { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw BiliError.badInput("未进入指定阶段")
    }

    func testInvalidBatchNoPartialInsertAndDedup() async throws {
        let engine = TaskEngine(root: folder)
        do { try await engine.enqueue(["av1", "??? "], options: .init()); XCTFail() }
        catch { XCTAssertTrue(error is BiliError) }
        let initial = await engine.snapshot()
        XCTAssertTrue(initial.isEmpty)
        let identifiers = try await engine.enqueue(["av1", "AV1", "https://www.bilibili.com/video/av1"], options: .init())
        XCTAssertEqual(identifiers.count, 1)
        let duplicates = try await engine.enqueue(["av1"], options: .init())
        XCTAssertTrue(duplicates.isEmpty)
    }

    func testRevisitedMediaStageAndFrameIndexes() async throws {
        let engine = TaskEngine(root: folder) { _, _, report in
            await report(.downloading, 0.23, "下载音频", nil)
            await report(.transcribing, 0.3, "转写", nil)
            await report(.downloading, 0.54, "下载画面", nil)
            throw BiliError.network("下载画面失败")
        }
        let ids = try await engine.enqueue(["av1"], options: .init())
        await engine.schedule(Set(ids))
        await engine.drain()
        let jobs = await engine.snapshot()
        let job = try XCTUnwrap(jobs.first)
        XCTAssertEqual(job.stage, .failed)
        XCTAssertEqual(job.doneStages, [.transcribing, .downloading])
        XCTAssertEqual(JobVisuals.stepStates(for: job)[1], .failed)

        let dir = folder.appending(path: job.id.uuidString)
        let indexes = ["frames.json", "vision-frames.json"].map { dir.appending(path: $0) }
        for index in indexes { try Data("[]".utf8).write(to: index) }
        var options = job.options
        options.interval += 1
        try await engine.edit(job.id, options: options)
        for index in indexes { XCTAssertFalse(FileManager.default.fileExists(atPath: index.path)) }
    }

    func testSerialQueuePauseResumeAndDeletion() async throws {
        let events = Mutex<[String]>([])
        let engine = TaskEngine(root: folder) { job, _, report in
            let previous = events.withLock { log in
                let value = log.count
                log.append("start")
                return value
            }
            defer { events.withLock { $0.append("end") } }
            await report(.transcribing, 0.3, "转写中", nil)
            if previous == 0 { try await Task.sleep(for: .seconds(30)) }
        }
        let ids = try await engine.enqueue(["av1", "av2"], options: .init())
        await engine.schedule(Set(ids))
        let run = Task { await engine.drain() }
        try await waitFor(engine, .transcribing)
        let overlapping = await engine.drain()
        XCTAssertFalse(overlapping)
        await engine.pause(ids[0])
        _ = await run.value
        let stopped = await engine.snapshot()
        XCTAssertEqual(stopped.map(\.stage), [.paused, .success])
        await engine.schedule([ids[0]])
        await engine.drain()
        XCTAssertEqual(events.withLock { $0 }, ["start", "end", "start", "end", "start", "end"])
        try await engine.remove([ids[0]])
        let recovered = await TaskEngine(root: folder).snapshot()
        XCTAssertEqual(recovered.map(\.id), [ids[1]])
        XCTAssertEqual(recovered.first?.stage, .success)
    }

    func testSystemExpiryAndInterruptedRestart() async throws {
        let engine = TaskEngine(root: folder) { _, _, report in
            await report(.summarizing, 0.75, "正在生成", nil)
            try await Task.sleep(for: .seconds(30))
        }
        let ids = try await engine.enqueue(["av9"], options: .init())
        await engine.schedule(Set(ids))
        let run = Task { await engine.drain() }
        try await waitFor(engine, .summarizing)
        let interrupted = await TaskEngine(root: folder).snapshot()
        XCTAssertEqual(interrupted.first?.stage, .queued)
        await engine.expire()
        let completed = await run.value
        XCTAssertFalse(completed)
        let reloaded = await TaskEngine(root: folder).snapshot()
        XCTAssertEqual(reloaded.first?.stage, .systemPaused)
        XCTAssertEqual(reloaded.first?.fraction, 0.75)
    }

    func testCheckpointFailureIsNotSuccess() async throws {
        let engine = TaskEngine(root: folder) { _, directory, _ in
            let path = directory.appending(path: "task.json")
            try FileManager.default.removeItem(at: path)
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
        }
        let ids = try await engine.enqueue(["av4"], options: .init())
        await engine.schedule(Set(ids))
        let ok = await engine.drain()
        XCTAssertFalse(ok)
        let jobs = await engine.snapshot()
        XCTAssertEqual(jobs.first?.stage, .failed)
    }

    func testPipelineResumesFromSubtitleAndWritesFinalNote() async throws {
        let calls = Mutex(0)
        let engine = TaskEngine(root: folder) { job, directory, report in
            let llm = LLMClient(provider: job.options.provider, apiKey: { "testing" }, send: { request in
                calls.withLock { $0 += 1 }
                let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (Data(###"{"choices":[{"message":{"content":"## 一段笔记 *Content-[00:03]"}}]}"###.utf8), response)
            })
            try await NotePipeline(job: job, folder: directory, client: llm, report: report).process()
        }
        var options = NoteOptions()
        options.provider = LLMProvider(baseURL: "https://model.invalid/v1", model: "offline")
        let ids = try await engine.enqueue(["av3"], options: options)
        let dir = folder.appending(path: ids[0].uuidString)
        let info = VideoInfo(bvid: "BV1GJ411x7h7", aid: 3, cid: 42, title: "样片", desc: "", owner: "",
                             cover: "", duration: 10, tname: "", webpageUrl: "https://www.bilibili.com/video/av3?p=2")
        let subtitle = Transcript.recognized([.init(start: 0, end: 10, text: "这是字幕")], language: "zh", source: "test")
        try JSONEncoder().encode(VideoDetails(info: info, transcript: subtitle)).write(to: dir.appending(path: "details.json"))
        await engine.schedule(Set(ids))
        let completed = await engine.drain()
        let result = await engine.snapshot()
        XCTAssertTrue(completed, result.first?.message ?? "")
        XCTAssertEqual(result.first?.info?.title, "样片")
        XCTAssertEqual(calls.withLock { $0 }, 1)
        let text = try String(contentsOf: dir.appending(path: "note.md"), encoding: .utf8)
        XCTAssertTrue(text.contains("?p=2&t=3"))
        let original = try JSONDecoder().decode(NotePipeline.Speech.self, from: Data(contentsOf: dir.appending(path: "speech.json")))
        XCTAssertEqual(original.transcript?.fullText, "这是字幕")
    }

    func testTextOnlyDoesNotSendFramesOrAttemptVisionFallback() async throws {
        var options = NoteOptions()
        options.provider = LLMProvider(baseURL: "https://model.invalid/v1", model: "text", textOnly: true)
        options.prompt.formats = ["screenshot"]
        let job = NoteJob(input: "av3", options: options)
        let info = VideoInfo(bvid: "BV1GJ411x7h7", aid: 3, cid: 42, title: "样片", desc: "", owner: "",
                             cover: "", duration: 3, tname: "", webpageUrl: "https://www.bilibili.com/video/av3")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let details = folder.appending(path: "details.json")
        try JSONEncoder().encode(VideoDetails(info: info, transcript: nil)).write(to: details)
        let speech = folder.appending(path: "speech.json")
        try JSONEncoder().encode(NotePipeline.Speech(noAudio: true)).write(to: speech)
        let llm = LLMClient(provider: options.provider, apiKey: { "test" }, send: { request in
            let body = String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self)
            XCTAssertTrue(body.contains("文字原文"))
            XCTAssertFalse(body.contains("image_url"))
            XCTAssertFalse(body.contains("Screenshot-"))
            return (Data(#"{"choices":[{"message":{"content":"笔记"}}]}"#.utf8),
                    HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)!)
        })
        let pipeline = NotePipeline(job: job, folder: folder, client: llm) { stage, _, _, _ in
            XCTAssertNotEqual(stage, .downloading)
        }
        do {
            try await pipeline.process()
            XCTFail("没有文字输入时应明确提示切换模型")
        } catch BiliError.badInput(let message) {
            XCTAssertTrue(message.contains("支持图片"))
        }
        let subtitle = Transcript.recognized([.init(start: 0, end: 3, text: "文字原文")], language: "zh", source: "test")
        try JSONEncoder().encode(NotePipeline.Speech(transcript: subtitle)).write(to: speech)
        try await pipeline.process()
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appending(path: "note.md").path))
    }

    func testSilentVideoUsesFramesAndKeepsScreenshotAfterCleanup() async throws {
        var options = NoteOptions()
        options.provider = LLMProvider(baseURL: "https://model.invalid/v1", model: "offline")
        options.prompt.formats = ["screenshot"]
        let job = NoteJob(input: "av3", options: options)
        let info = VideoInfo(bvid: "BV1GJ411x7h7", aid: 3, cid: 42, title: "无声样片", desc: "", owner: "",
                             cover: "", duration: 3, tname: "", webpageUrl: "https://www.bilibili.com/video/av3")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(VideoDetails(info: info, transcript: nil)).write(to: folder.appending(path: "details.json"))
        try await makeVideo(folder.appending(path: "video.mp4"), levels: [40, 120, 220])
        let llm = LLMClient(provider: options.provider, apiKey: { "testing" }, send: { request in
            let payload = String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self)
            XCTAssertTrue(payload.contains(PromptKit.visionOnly))
            XCTAssertTrue(payload.contains("data:image/jpeg;base64,"))
            let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Data(#"{"choices":[{"message":{"content":"画面由暗转亮 *Screenshot-[00:01]"}}]}"#.utf8), response)
        })
        try await NotePipeline(job: job, folder: folder, client: llm) { stage, _, _, _ in
            XCTAssertNotEqual(stage, .transcribing)
        }.process()
        let text = try String(contentsOf: folder.appending(path: "note.md"), encoding: .utf8)
        XCTAssertTrue(text.contains("/local-img/0"))
        let speech = try JSONDecoder().decode(NotePipeline.Speech.self, from: Data(contentsOf: folder.appending(path: "speech.json")))
        XCTAssertTrue(speech.noAudio)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appending(path: "images/0.jpg").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appending(path: "video.mp4").path))
        let exported = try await NoteDocument.portable(markdown: text, directory: folder)
        XCTAssertTrue(exported.contains("data:image/jpeg;base64,"))
    }

    func testVisionOnlyComparesBurnedInCaptionsSeparately() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let video = folder.appending(path: "captions.mp4")
        // 三帧背景一致，仅中间一帧底部字幕条不同。
        try await makeVideo(video, levels: [80, 80, 80])
        let normal = try await MediaKit.extractFrames(from: video, into: folder, intervalSec: 1, cols: 1, rows: 1)
        let visual = try await MediaKit.extractFrames(from: video, into: folder, intervalSec: 1,
                                                      cols: 1, rows: 1, visionOnly: true)
        XCTAssertEqual(normal.count, 1)
        XCTAssertEqual(visual.count, 2)
    }

    func testEmptyTranscriptFallsBackToVisionOnly() async throws {
        var options = NoteOptions()
        options.provider = LLMProvider(baseURL: "https://model.invalid/v1", model: "offline")
        options.prompt.formats = ["screenshot"]
        let job = NoteJob(input: "av3", options: options)
        let info = VideoInfo(bvid: "BV1GJ411x7h7", aid: 3, cid: 42, title: "只有音乐的样片", desc: "", owner: "",
                             cover: "", duration: 3, tname: "", webpageUrl: "https://www.bilibili.com/video/av3")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(VideoDetails(info: info, transcript: nil)).write(to: folder.appending(path: "details.json"))
        // 模拟本地转写被事件过滤后为空（纯音乐）：有 transcript 但没有片段也没有全文
        let empty = NotePipeline.Speech(transcript: Transcript.recognized([], language: "en", source: "local-sensevoice"),
                                        noAudio: false)
        try JSONEncoder().encode(empty).write(to: folder.appending(path: "speech.json"))
        try await makeVideo(folder.appending(path: "video.mp4"), levels: [40, 120, 220])
        let llm = LLMClient(provider: options.provider, apiKey: { "testing" }, send: { request in
            let payload = String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self)
            XCTAssertTrue(payload.contains(PromptKit.visionOnly))
            XCTAssertTrue(payload.contains("data:image/jpeg;base64,"))
            let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Data(#"{"choices":[{"message":{"content":"画面由暗转亮 *Screenshot-[00:01]"}}]}"#.utf8), response)
        })
        try await NotePipeline(job: job, folder: folder, client: llm) { stage, _, _, _ in
            XCTAssertNotEqual(stage, .transcribing)
        }.process()
        let text = try String(contentsOf: folder.appending(path: "note.md"), encoding: .utf8)
        XCTAssertTrue(text.contains("/local-img/0"))
    }
}

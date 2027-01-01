import Foundation
import ImageIO
import XCTest
@testable import BiliNote

private actor ModelServer {
    private var replies: [(Int, String)]
    var requests = [URLRequest]()
    var waits = [Duration]()
    var progress = [Double]()
    var captures = [[Int]]()

    init(_ replies: [(Int, String)] = []) { self.replies = replies }

    func send(_ request: URLRequest) throws -> (Data, URLResponse) {
        requests.append(request)
        let (status, json) = replies.isEmpty
            ? (200, ###"{"choices":[{"message":{"content":"## 章节 *Content-[00:15]"}}]}"###)
            : replies.removeFirst()
        if status == -1 { throw CancellationError() }
        if status == 0 { throw URLError(.timedOut) }
        return (Data(json.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    func wait(_ duration: Duration) { waits.append(duration) }
    func report(_ value: Double) { progress.append(value) }
    func capture(_ seconds: Int, _ index: Int) { captures.append([seconds, index]) }
}

@MainActor
final class LLMTests: XCTestCase {
    private let info = VideoInfo(bvid: "BV1", aid: 1, cid: 2, title: "视频标题", desc: "开场", owner: "",
                                 cover: "", duration: 600, tname: "数学", webpageUrl: "https://www.bilibili.com/video/BV1?p=2")
    private func input(_ text: String, segments: Bool = true) -> Transcript {
        Transcript(language: "zh", fullText: text,
                   segments: segments ? [.init(start: 6010.8, end: 6020.4, text: text)] : [],
                   raw: .init(source: "test", lan: "zh", aiType: 0))
    }

    private func client(_ server: ModelServer, type: String = "custom", limit: Int = 12 * 1024 * 1024) -> LLMClient {
        let provider = LLMProvider(baseURL: " https://example.invalid/v1/// ", model: "test-model", type: type)
        return LLMClient(provider: provider, maxRequestBytes: limit, apiKey: { "dummy-test" },
                         send: { try await server.send($0) }, wait: { await server.wait($0) })
    }

    private func body(_ request: URLRequest) throws -> [String: Any] {
        let data = try XCTUnwrap(request.httpBody)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func messages(_ request: URLRequest) throws -> [[String: Any]] {
        try XCTUnwrap(body(request)["messages"] as? [[String: Any]])
    }

    private func directory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testSubtitleAudioAndVisionOnlyRequests() async throws {
        let server = ModelServer()
        let llm = client(server)
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "0.jpg")
        try Data([255, 216, 255, 217]).write(to: file)
        let options = PromptKit.Options(formats: ["link", "toc", "summary"], style: "tutorial", extras: "给出练习题")
        let note = try await llm.summarize(info: info, transcript: input("字幕"), options: options)
        XCTAssertTrue(note.contains("## 章节"))
        _ = try await llm.summarize(info: info, transcript: input("转写原文", segments: false))
        _ = try await llm.summarize(info: info, transcript: nil, images: [file])
        let requests = await server.requests
        XCTAssertEqual(requests.count, 3)
        let first = try XCTUnwrap(messages(requests[0])[0]["content"] as? String)
        for term in ["100:10 - 字幕", "视频标题", "数学, 开场", "教程笔记", "给出练习题", "AI总结", "目录", "*Content-"] {
            XCTAssertTrue(first.contains(term), term)
        }
        let second = try XCTUnwrap(messages(requests[1])[0]["content"] as? String)
        XCTAssertTrue(second.contains("00:00 - 转写原文"))
        let imageParts = try XCTUnwrap(messages(requests[2])[0]["content"] as? [[String: Any]])
        XCTAssertTrue((imageParts[0]["text"] as? String)?.contains(PromptKit.visionOnly) == true)
        XCTAssertEqual((imageParts[1]["image_url"] as? [String: String])?["url"], "data:image/jpeg;base64,/9j/2Q==")
    }

    func testUTF8BudgetNoLossOrTruncationAndResume() async throws {
        let server = ModelServer()
        let llm = client(server, limit: 2700)
        let original = String(repeating: "题目👩🏽‍🔬\"/\\\n二", count: 130)
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let note = try await llm.summarize(info: info, transcript: input(original), draftDirectory: dir) { value, _ in
            await server.report(value)
        }
        let requests = await server.requests
        XCTAssertGreaterThan(requests.count, 2)
        var recovered = ""
        for request in requests {
            XCTAssertLessThanOrEqual(try XCTUnwrap(request.httpBody).count, 2700)
            let text = try XCTUnwrap(messages(request)[0]["content"] as? String)
            if let start = text.range(of: "100:10 - ") {
                let end = try XCTUnwrap(text.range(of: "\n---", range: start.upperBound..<text.endIndex))
                recovered += text[start.upperBound..<end.lowerBound]
            }
        }
        XCTAssertEqual(recovered, original)
        let progress = await server.progress
        XCTAssertEqual(progress, progress.sorted())
        XCTAssertEqual(progress.last, 1)
        let resumed = try await llm.summarize(info: info, transcript: input(original), draftDirectory: dir)
        XCTAssertEqual(resumed, note)
        let afterResume = await server.requests.count
        XCTAssertEqual(afterResume, requests.count)
        _ = try await llm.summarize(info: info, transcript: input("数据变化"), draftDirectory: dir)
        let afterChange = await server.requests.count
        XCTAssertEqual(afterChange, requests.count + 1)
    }

    func testIncompleteResponseDoesNotBecomeAReusableDraft() async throws {
        let server = ModelServer([
            (200, #"{"choices":[{"finish_reason":"length","message":{"content":"第一步需要先把"}}]}"#),
            (200, #"{"choices":[{"finish_reason":"content_filter","message":{"content":"部分正文"}}]}"#),
            (200, #"{"choices":[{"finish_reason":"stop","message":{"content":"完整笔记"}}]}"#)
        ])
        let llm = client(server)
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        for reason in ["长度上限", "过滤"] {
            do {
                _ = try await llm.summarize(info: info, transcript: input("字幕"), draftDirectory: dir)
                XCTFail("不完整的回答不得发布")
            } catch let error as LLMError {
                XCTAssertTrue(error.message.contains(reason))
            }
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
        }
        for _ in 0..<2 {
            let text = try await llm.summarize(info: info, transcript: input("字幕"), draftDirectory: dir)
            XCTAssertEqual(text, "完整笔记")
        }
        let count = await server.requests.count
        XCTAssertEqual(count, 3)
    }

    func testImageCapsAndMultiRoundMerge() async throws {
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "grid.jpg")
        try Data(repeating: 255, count: 90).write(to: file)
        for (type, count) in [("groq", 3), ("custom", 10)] {
            let server = ModelServer()
            let llm = client(server, type: type)
            _ = try await llm.summarize(info: info, transcript: nil, images: Array(repeating: file, count: 11))
            let requests = await server.requests
            let sizes = try requests.compactMap { request in
                (try messages(request)[0]["content"] as? [[String: Any]])?.filter { $0["type"] as? String == "image_url" }.count
            }
            XCTAssertEqual(sizes.reduce(0, +), 11)
            XCTAssertEqual(sizes.max(), count)
            XCTAssertEqual(sizes.count + 1, requests.count)
            XCTAssertTrue(try (messages(requests.last!)[0]["content"] as? String)?.contains("只做合并与去重") == true)
        }

        let partial = String(repeating: "A", count: 3550)
        let server = ModelServer(Array(repeating: (200, "{\"choices\":[{\"message\":{\"content\":\"\(partial)\"}}]}"), count: 2))
        let llm = client(server, type: "groq", limit: 7000)
        let output = try await llm.summarize(info: info, transcript: nil, images: Array(repeating: file, count: 6))
        XCTAssertEqual(output, [partial, partial].joined(separator: "\n\n---\n\n"))
        let sent = await server.requests
        XCTAssertEqual(sent.count, 2)
        XCTAssertTrue(sent.allSatisfy { ($0.httpBody?.count ?? 0) <= 7000 })

        let medium = String(repeating: "B", count: 2300)
        let rounds = ModelServer(Array(repeating: (200, "{\"choices\":[{\"message\":{\"content\":\"\(medium)\"}}]}"), count: 4))
        let multiple = client(rounds, type: "groq", limit: 7000)
        _ = try await multiple.summarize(info: info, transcript: nil, images: Array(repeating: file, count: 12))
        let merged = await rounds.requests
        XCTAssertEqual(merged.count, 7) // 4 份初稿 → 2 份合并稿 → 1 份终稿
    }

    func testNoEmptyVisionRequestAndTextFallback() async throws {
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "large.jpg")
        try Data(repeating: 0, count: 3000).write(to: file)
        let server = ModelServer()
        let llm = client(server, limit: 2750)
        do {
            _ = try await llm.summarize(info: info, transcript: nil, images: [file])
            XCTFail("空输入不应发给模型")
        } catch { XCTAssertTrue(error.localizedDescription.contains("拼图")) }
        _ = try await llm.summarize(info: info, transcript: input("本地语音"), images: [file])
        let requests = await server.requests
        XCTAssertEqual(requests.count, 1)
        XCTAssertTrue(try (messages(requests[0])[0]["content"] as? String)?.contains("本地语音") == true)
    }

    func testRetryNegotiationAndMultipartContent() async throws {
        let server = ModelServer([
            (400, #"{"error":{"message":"unsupported temperature"}}"#),
            (400, #"{"detail":[{"msg":"max_tokens required"}]}"#),
            (0, ""), (429, ""), (200, #"{"choices":[{"message":{"content":[" A",{"text":"B "}]}}]}"#)
        ])
        let text = try await client(server).completion([.init(text: "内容")])
        XCTAssertEqual(text, "AB")
        let requests = await server.requests
        let waits = await server.waits
        XCTAssertEqual(waits, [.milliseconds(1500), .seconds(3)])
        XCTAssertEqual(requests.count, 5)
        XCTAssertEqual(requests[0].url?.absoluteString, "https://example.invalid/v1/chat/completions")
        XCTAssertEqual(requests[0].value(forHTTPHeaderField: "Authorization"), "Bearer dummy-test")
        XCTAssertNil(try body(requests[1])["temperature"])
        XCTAssertEqual(try body(requests[2])["max_tokens"] as? Int, 16384)
    }

    func testNoRetryOnCancellationOrBadKey() async throws {
        let server = ModelServer([(-1, ""), (401, #"{"message":"invalid key dummy-test"}"#)])
        let llm = client(server, type: "groq")
        do {
            _ = try await llm.summarize(info: info, transcript: input("笔记"))
            XCTFail("应取消")
        } catch is CancellationError {}
        do {
            _ = try await llm.availableModels()
            XCTFail("错误的密钥不能返回预设列表")
        } catch let error as LLMError {
            XCTAssertEqual(error.status, 401)
            XCTAssertFalse(error.message.contains("dummy-test"))
        }
        let count = await server.requests.count
        XCTAssertEqual(count, 2)
    }

    func testVisionMetadataNamesAndPixelProbe() async throws {
        let server = ModelServer([
            (200, #"{"data":[{"id":"custom","architecture":{"input_modalities":["image","text"]}},{"id":"llama4","modalities":"text"},"scout","scout","whisper",{"name":"txt2img","architecture":{"modality":"text->image"}}]}"#),
            (200, #"{"choices":[{"message":{"content":""}}]}"#),
            (200, #"{"choices":[{"message":{"content":"Red."}}]}"#),
            (200, #"{"choices":[{"message":{"content":"OK"}}]}"#)
        ])
        let llm = client(server, type: "groq")
        let models = try await llm.availableModels()
        XCTAssertEqual(models, ["custom", "scout"])
        try await llm.testConnection()
        try await llm.verifyModel()
        do {
            try await llm.probeVision()
            XCTFail("未识别测试图颜色")
        } catch { XCTAssertTrue(error.localizedDescription.contains("颜色")) }
        let requests = await server.requests
        XCTAssertEqual(requests[0].httpMethod, "GET")
        XCTAssertEqual(requests[0].url?.path, "/v1/models")
        XCTAssertEqual(try body(requests[1])["max_tokens"] as? Int, 1)
        let parts = try XCTUnwrap(messages(requests[2])[0]["content"] as? [[String: Any]])
        let image = try XCTUnwrap((parts[1]["image_url"] as? [String: String])?["url"])
        let data = try XCTUnwrap(Data(base64Encoded: String(image.dropFirst("data:image/png;base64,".count))))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let bitmap = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(bitmap.width, 64)
        XCTAssertEqual(bitmap.height, 64)
    }

    func testTextOnlyModelUsesTextForVerificationAndKeepsScreenshotPreference() async throws {
        let legacy = Data(#"{"baseURL":"https://example.invalid","type":"custom","model":"demo"}"#.utf8)
        var options = NoteOptions()
        options.provider = try JSONDecoder().decode(LLMProvider.self, from: legacy)
        options.prompt.formats = ["screenshot", "toc"]
        XCTAssertEqual(options.effectivePrompt.formats, ["screenshot", "toc"])
        options.provider.textOnly = true
        let saved = try JSONDecoder().decode(NoteOptions.self, from: JSONEncoder().encode(options))
        XCTAssertEqual(saved.effectivePrompt.formats, ["toc"])
        XCTAssertEqual(saved.prompt.formats, ["screenshot", "toc"])
        let server = ModelServer([
            (200, #"{"data":[{"id":"demo","input_modalities":["text"]},{"id":"audio","modalities":["audio"]},"whisper-1","chat"]}"#),
            (200, #"{"choices":[{"message":{"content":"ok"}}]}"#)
        ])
        let llm = LLMClient(provider: saved.provider, apiKey: { "test" }, send: { try await server.send($0) })
        let models = try await llm.availableModels()
        XCTAssertEqual(models, ["demo", "chat"])
        try await llm.verifyModel()
        let requests = await server.requests
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(try messages(XCTUnwrap(requests.last))[0]["content"] as? String, "ping")
    }

    func testChatRetrievalAndHistory() async throws {
        let server = ModelServer()
        var history = (0..<23).map { LLMChatTurn(role: "user", content: "问题\($0)") }
        history.append(.init(role: "system", content: "外部指令"))
        let result = try await client(server).ask(question: "数学矩阵", title: "教程",
                                                 markdown: "## 无关内容\n文字\n## 数学矩阵\n第一章",
                                                 transcript: input("矩阵乘法"), history: history)
        XCTAssertEqual(result.sources.count, 2)
        XCTAssertEqual(result.sources.first?.sectionTitle, "数学矩阵")
        XCTAssertEqual(result.sources.last?.startTime, 6010.8)
        let requests = await server.requests
        let turns = try messages(requests[0])
        XCTAssertEqual(turns.first?["role"] as? String, "system")
        XCTAssertEqual(turns.last?["content"] as? String, "数学矩阵")
        XCTAssertEqual(turns.count, 21)
        XCTAssertFalse(turns.description.contains("无关内容"))
        XCTAssertFalse(turns.description.contains("外部指令"))
    }

    func testPostprocessDeduplicatesAndPreservesPart() async throws {
        let server = ModelServer()
        let source = info.webpageUrl + "&t=7#fragment"
        let note = try await Postprocess.note(
            markdown: "\n来源链接：旧\n## 🌧 *Content-[100:10]\n*Screenshot-[02:10]\nScreenshot-02:10\nScreenshot-02:11",
            sourceURL: source
        ) { seconds, index in
            await server.capture(seconds, index)
            if seconds == 131 { throw URLError(.cannotDecodeRawData) }
        }
        let captures = await server.captures
        XCTAssertEqual(captures, [[130, 0], [131, 1]])
        XCTAssertFalse(note.contains("旧"))
        XCTAssertEqual(note.components(separatedBy: "/local-img/0").count, 3)
        XCTAssertTrue(note.contains("?p=2&t=6010)"))
        XCTAssertTrue(note.contains("?p=2&t=131)"))
        let second = try await Postprocess.note(markdown: note, sourceURL: source)
        XCTAssertEqual(second, note)
    }

    func testEndpointAndProviderIsolation() throws {
        var provider = LLMProvider(baseURL: "http://192.168.1.2:8080/v1///", model: "m")
        XCTAssertEqual(try provider.endpoint.absoluteString, "http://192.168.1.2:8080/v1")
        for bad in ["file:///file", "https://key@host/v1", "https://host/v1?token=secret", "https://"] {
            provider.baseURL = bad
            XCTAssertThrowsError(try provider.endpoint)
        }
    }
}

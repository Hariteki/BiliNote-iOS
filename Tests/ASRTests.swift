import AVFoundation
import Synchronization
import XCTest
@testable import BiliNote

final class ASRTests: XCTestCase, @unchecked Sendable {
    private var samples: URL { TestPaths.resources.appending(path: "SenseVoice") }
    private var vad: URL { TestPaths.resources.appending(path: "silero_vad.onnx") }

    private func makeAudio(seconds: Int = 5) throws -> URL {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString).appendingPathExtension("wav")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let output = try AVAudioFile(forWriting: url, settings: format.settings)
        let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000))
        pcm.frameLength = 16_000
        let data = try XCTUnwrap(pcm.floatChannelData?[0])
        for i in 0..<16_000 { data[i] = Float(sin(Double(i) * 0.25)) / 5 }
        for _ in 0..<seconds { try output.write(from: pcm) }
        return url
    }

    func testBCutSplitsCommitsAndPolls() async throws {
        let file = try makeAudio()
        defer { try? FileManager.default.removeItem(at: file) }
        let data = try Data(contentsOf: file)
        let requests = Mutex<[URLRequest]>([])
        let chunk = data.count / 2 + 1
        let mock = ASRHTTP { request in
            requests.withLock { $0.append(request) }
            let body: [String: Any]
            switch request.url?.path {
            case "/x/bcut/rubick-interface/resource/create":
                body = ["in_boss_key": "test", "resource_id": 9, "upload_id": "upload", "per_size": chunk,
                        "upload_urls": ["https://upload.invalid/1", "https://upload.invalid/2"]]
            case "/1", "/2":
                return .init(status: 200, etag: "\"" + (request.url?.lastPathComponent ?? "") + "\"")
            case "/x/bcut/rubick-interface/resource/create/complete":
                body = ["download_url": "https://download.invalid/audio"]
            case "/x/bcut/rubick-interface/task":
                body = ["task_id": "a+b"]
            case "/x/bcut/rubick-interface/task/result":
                body = ["state": 4, "result": #"{"utterances":[{"start_time":100,"end_time":2000,"transcript":" 你好 "},{"transcript":" "}]}"#]
            default:
                throw ASRError("意外请求")
            }
            return .init(status: 200, data: try JSONSerialization.data(withJSONObject: ["code": 0, "data": body]))
        }
        let transcript = try await BCutASR(http: mock).transcribe(file)
        XCTAssertEqual(transcript.fullText, "你好")
        XCTAssertEqual(transcript.segments.first?.start, 0.1)
        XCTAssertEqual(transcript.segments.first?.end, 2)
        let history = requests.withLock { $0 }
        XCTAssertEqual(history.map(\.httpMethod), ["POST", "PUT", "PUT", "POST", "POST", "GET"])
        guard history.count == 6 else { return }
        XCTAssertEqual(try XCTUnwrap(history[1].httpBody) + XCTUnwrap(history[2].httpBody), data)
        let commit = try JSONSerialization.jsonObject(with: XCTUnwrap(history[3].httpBody)) as? [String: String]
        XCTAssertEqual(commit?["Etags"], "1,2")
        XCTAssertEqual(commit?["ResourceId"], "9")
        XCTAssertEqual(history[5].url?.query, "model_id=7&task_id=a%2Bb")
    }

    func testOpenAIUsesSupportedJSONFormatOnFirstAttempt() async throws {
        let file = try makeAudio()
        defer { try? FileManager.default.removeItem(at: file) }
        let requests = Mutex<[URLRequest]>([])
        let mock = ASRHTTP { request in
            requests.withLock { $0.append(request) }
            let form = String(decoding: request.httpBody?.prefix(500) ?? Data(), as: UTF8.self)
            if form.contains("verbose_json") { return .init(status: 400) }
            return .init(status: 200, data: Data(#"{"text":"hello"}"#.utf8))
        }
        let transcript = try await LLMASR(provider: .openAI, apiKey: "fixture", http: mock).transcribe(file)
        let sent = requests.withLock { $0 }
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent.first?.url?.host, "api.openai.com")
        XCTAssertEqual(transcript.raw.source, "openai:gpt-transcribe")
        XCTAssertEqual(transcript.fullText, "hello")
    }

    func testOpenAIFallbackAndGroqAuthError() async throws {
        let file = try makeAudio()
        defer { try? FileManager.default.removeItem(at: file) }
        let attempts = Mutex<[String: Int]>([:])
        let mock = ASRHTTP { req in
            attempts.withLock { $0[req.url?.host ?? "", default: 0] += 1 }
            let form = String(decoding: req.httpBody?.prefix(500) ?? Data(), as: UTF8.self)
            guard req.value(forHTTPHeaderField: "Authorization") == "Bearer fixture" else {
                throw ASRError("缺少认证")
            }
            if form.contains("whisper-large-v3-turbo") {
                return .init(status: 401, data: Data(#"{"error":{"message":"fixture is invalid"}}"#.utf8))
            }
            guard form.contains("whisper-1"), form.contains("verbose_json"), form.contains("audio.wav") else {
                return .init(status: 400)
            }
            return .init(status: 200, data: Data(#"{"languages":[{"code":"en"}],"text":" hello "}"#.utf8))
        }
        let transcript = try await LLMASR(provider: .openAI, apiKey: "fixture", http: mock).transcribe(file)
        XCTAssertEqual(transcript.language, "en")
        XCTAssertEqual(transcript.raw.source, "openai:whisper-1")
        XCTAssertEqual(transcript.segments.first?.end, 5)
        XCTAssertEqual(transcript.fullText, "hello")
        XCTAssertEqual(attempts.withLock { $0["api.openai.com"] }, 2)

        let compatible = try XCTUnwrap(URL(string: "https://compatible.invalid/v1"))
        let other = try await LLMASR(provider: .openAI, apiKey: "fixture", baseURL: compatible, http: mock).transcribe(file)
        XCTAssertEqual(other.raw.source, "openai:whisper-1")
        XCTAssertEqual(attempts.withLock { $0["compatible.invalid"] }, 3)

        do {
            _ = try await LLMASR(provider: .groq, apiKey: "fixture", http: mock).transcribe(file)
            XCTFail("认证错误不应成功")
        } catch let error as ASRError {
            XCTAssertFalse(error.message.contains("fixture"))
            XCTAssertTrue(error.message.contains("invalid"))
        }
        XCTAssertEqual(attempts.withLock { $0["api.groq.com"] }, 1)
    }

    func testSegmentsAndMissingResponse() throws {
        let response = Data(#"{"segments":[{"start":1,"end":12,"text":" hello "},{"text":""}],"language":"en"}"#.utf8)
        let transcript = try LLMASR.parse(response, duration: 5, source: "groq")
        XCTAssertEqual(transcript.fullText, "hello")
        XCTAssertEqual(transcript.segments.first?.start, 1)
        XCTAssertEqual(transcript.segments.first?.end, 5)
        XCTAssertThrowsError(try LLMASR.parse(Data("{}".utf8), duration: 5, source: "groq"))
    }

    func testAudioChunksHaveTracksAndContiguousTimeline() async throws {
        let file = try makeAudio()
        defer { try? FileManager.default.removeItem(at: file) }
        let input = try await ASRAudio(file)
        var cursor: Double = 0
        var urls: [URL] = []
        try await input.chunks(limit: 64_000) { part, offset, length in
            XCTAssertEqual(offset, cursor, accuracy: 0.001)
            let chunk = try await ASRAudio(part)
            XCTAssertLessThanOrEqual(chunk.bytes, 64_000)
            XCTAssertEqual(chunk.duration, length, accuracy: 0.15)
            urls.append(part)
            cursor += length
        }
        XCTAssertEqual(cursor, input.duration, accuracy: 0.001)
        XCTAssertGreaterThan(urls.count, 1)
        XCTAssertTrue(urls.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
    }

    func testPausingRecoveredDownloadCancelsUnderlyingTransfer() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let transfers = ModelTransfers(directory: folder)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PendingDownloadProtocol.self]
        let session = URLSession(configuration: config, delegate: transfers, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let active = session.downloadTask(with: try XCTUnwrap(URL(string: "https://model.invalid/model.int8.onnx")))
        active.taskDescription = ModelFile.model.name
        active.resume()
        let waiting = Task {
            try await transfers.waitForExistingDownloads(in: session) { bytes in
                XCTAssertEqual(bytes, ModelFile.tokens.bytes)
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        do {
            try await waiting.value
            XCTFail("暂停时应取消接管的任务")
        } catch is CancellationError {}
        XCTAssertTrue(active.state == .canceling || active.state == .completed)
    }

    func testModelIntegrityAndRemove() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let tokens = folder.appending(path: "tokens.txt")
        try Data("abc".utf8).write(to: tokens)
        XCTAssertFalse(try ModelFile.tokens.matches(tokens))
        let store = ASRModelStore(directory: folder, vad: nil, configuration: .ephemeral)
        let installed = await store.isInstalled()
        XCTAssertFalse(installed)
        do {
            try await store.install()
            XCTFail("缺少 VAD 不应开始下载")
        } catch let error as ASRError { XCTAssertTrue(error.message.contains("分段")) }
        try await store.remove()
        XCTAssertFalse(fm.fileExists(atPath: tokens.path))
    }

    func testSenseVoiceWithRealPCMAndVAD() async throws {
        let store = ASRModelStore(directory: samples, vad: vad, configuration: .ephemeral)
        guard await store.isInstalled() else { throw XCTSkip("需要 SenseVoice 和 Silero 测试资源") }
        let file = samples.appending(path: "test.wav")
        let engine = SenseVoiceASR(store: store)
        for mode: SenseVoiceASR.Mode in [.vad, .direct] {
            let values = Mutex<[Double]>([])
            let transcript = try await engine.transcribe(file, mode: mode) { value in values.withLock { $0.append(value) } }
            XCTAssertTrue(transcript.fullText.contains("早上"))
            XCTAssertEqual(transcript.language, "zh")
            XCTAssertEqual(transcript.raw.source, "local-sensevoice")
            XCTAssertGreaterThan(try XCTUnwrap(transcript.segments.first?.end), 4)
            let updates = values.withLock { $0 }
            XCTAssertEqual(updates, updates.sorted())
            XCTAssertEqual(updates.last, 1)
        }
    }

    func testSenseVoiceSpeechEventFilter() {
        // 音乐/掌声等事件标签 → 不是语音，丢弃
        XCTAssertFalse(SenseVoiceASR.isSpeechEvent("<|BGM|>"))
        XCTAssertFalse(SenseVoiceASR.isSpeechEvent("<|APPLAUSE|>"))
        XCTAssertFalse(SenseVoiceASR.isSpeechEvent("<|Laughter|>"))
        // 语音（含混合标签）→ 保留
        XCTAssertTrue(SenseVoiceASR.isSpeechEvent("<|Speech|>"))
        XCTAssertTrue(SenseVoiceASR.isSpeechEvent("<|Speech|><|BGM|>"))
        // 无标签 → 保守放行
        XCTAssertTrue(SenseVoiceASR.isSpeechEvent(nil))
        XCTAssertTrue(SenseVoiceASR.isSpeechEvent("<| |>"))
    }
}

private final class PendingDownloadProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {}
    override func stopLoading() {}
}

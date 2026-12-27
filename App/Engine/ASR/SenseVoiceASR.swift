import Foundation
import SherpaOnnxC

struct SenseVoiceASR: Sendable {
    enum Mode { case vad, direct }
    static let shared = SenseVoiceASR()
    var store = ASRModelStore.shared
    /// 识别器执行后端："cpu"（默认）或 "coreml"（CoreML EP）。
    /// 真机实测（61.5s 语音）：cpu RTF≈0.02，coreml RTF≈0.05 反而慢一倍多，
    /// 故默认保持 cpu；coreml 仅作可选实验开关保留。
    var provider = "cpu"

    func transcribe(_ audio: URL, mode: Mode = .vad,
                    progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> Transcript {
        let input = try await ASRAudio(audio)
        guard mode != .direct || input.duration <= 30 else {
            throw ASRError("整段识别仅适用于 30 秒内的短音频，请使用自动分段")
        }
        return try await store.withFiles { files in
            try await Self.recognize(input, files, mode: mode, provider: provider, progress: progress)
        }
    }

    private static func recognize(_ audio: ASRAudio, _ files: ASRModelStore.Files,
                                  mode: Mode, provider: String, progress: @Sendable (Double) -> Void) async throws -> Transcript {
        try Task.checkCancellation()
        progress(0)
        let strings = CStringStorage()
        defer { withExtendedLifetime(strings) {} }
        var config = SherpaOnnxOfflineRecognizerConfig()
        config.feat_config.sample_rate = 16_000
        config.feat_config.feature_dim = 80
        config.model_config.sense_voice.model = try strings.add(files.model.path)
        config.model_config.tokens = try strings.add(files.tokens.path)
        config.model_config.sense_voice.language = try strings.add("auto")
        config.model_config.sense_voice.use_itn = 1
        config.model_config.num_threads = Int32(min(4, max(2, ProcessInfo.processInfo.activeProcessorCount)))
        config.model_config.provider = try strings.add(provider)
        config.decoding_method = try strings.add("greedy_search")
        guard let recognizer = SherpaOnnxCreateOfflineRecognizer(&config) else {
            throw ASRError("本地转写模型加载失败")
        }
        defer { SherpaOnnxDestroyOfflineRecognizer(recognizer) }

        var segments: [Transcript.Segment] = []
        var language: String?
        func decode(_ samples: UnsafePointer<Float>, count: Int32, start: Int64) throws {
            try Task.checkCancellation()
            if count < 800 { return }
            guard let stream = SherpaOnnxCreateOfflineStream(recognizer) else {
                throw ASRError("无法创建本地转写流")
            }
            defer { SherpaOnnxDestroyOfflineStream(stream) }
            SherpaOnnxAcceptWaveformOffline(stream, 16_000, samples, count)
            SherpaOnnxDecodeOfflineStream(recognizer, stream)
            try Task.checkCancellation()
            guard let result = SherpaOnnxGetOfflineStreamResult(stream) else {
                throw ASRError("本地转写结果读取失败")
            }
            defer { SherpaOnnxDestroyOfflineRecognizerResult(result) }
            guard let raw = result.pointee.text else { return }
            let text = String(cString: raw).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return }
            // SenseVoice 对纯音乐/环境声也会吐出文本占位（如把 BGM 听成「The.」），
            // 事件标签不含 speech 的片段直接丢弃，避免垃圾转写挡住后续的纯画面识别兜底。
            guard Self.isSpeechEvent(result.pointee.event.map { String(cString: $0) }) else { return }
            if language == nil, let tag = result.pointee.lang {
                let code = String(cString: tag).trimmingCharacters(in: CharacterSet(charactersIn: "<|> \n")).lowercased()
                if !code.isEmpty { language = code }
            }
            let from = (Double(start) / 160).rounded() / 100
            let to = ((Double(start) + Double(count)) / 160).rounded() / 100
            segments.append(.init(start: from, end: to, text: text))
        }

        switch mode {
        case .direct:
            var all: [Float] = []
            try await audio.readPCM { pcm in
                guard all.count + pcm.count <= 31 * 16_000 else { throw MediaKitError.invalidDuration }
                all.append(contentsOf: pcm)
            }
            try all.withUnsafeBufferPointer { pcm in
                if let p = pcm.baseAddress { try decode(p, count: Int32(pcm.count), start: 0) }
            }
        case .vad:
            var vadConfig = SherpaOnnxVadModelConfig()
            vadConfig.silero_vad.model = try strings.add(files.vad.path)
            vadConfig.silero_vad.threshold = 0.5
            vadConfig.silero_vad.min_silence_duration = 0.35
            vadConfig.silero_vad.min_speech_duration = 0.25
            vadConfig.silero_vad.max_speech_duration = 20
            vadConfig.silero_vad.window_size = 512
            vadConfig.sample_rate = 16_000
            vadConfig.num_threads = 1
            vadConfig.provider = try strings.add("cpu")
            guard let vad = SherpaOnnxCreateVoiceActivityDetector(&vadConfig, 30) else {
                throw ASRError("语音分段模型加载失败")
            }
            defer { SherpaOnnxDestroyVoiceActivityDetector(vad) }
            var total = 0
            var lastReport = 0
            func drain() throws {
                while SherpaOnnxVoiceActivityDetectorEmpty(vad) == 0 {
                    guard let segment = SherpaOnnxVoiceActivityDetectorFront(vad) else {
                        throw ASRError("语音分段读取失败")
                    }
                    defer {
                        SherpaOnnxDestroySpeechSegment(segment)
                        SherpaOnnxVoiceActivityDetectorPop(vad)
                    }
                    if let ptr = segment.pointee.samples {
                        try decode(ptr, count: segment.pointee.n, start: segment.pointee.start)
                    }
                    progress(min(0.99, Double(total) / (16_000 * audio.duration)))
                    lastReport = total
                }
            }

            // 媒体包边界与 VAD 窗口无关。跨包保留尾部，最后一次性 flush。
            var window: [Float] = []
            window.reserveCapacity(512)
            func feed() throws {
                window.withUnsafeBufferPointer { buf in
                    SherpaOnnxVoiceActivityDetectorAcceptWaveform(vad, buf.baseAddress, Int32(buf.count))
                }
                total += window.count
                window.removeAll(keepingCapacity: true)
                try drain()
                if total - lastReport >= 16_000 {
                    progress(min(0.99, Double(total) / (16_000 * audio.duration)))
                    lastReport = total
                }
            }
            try await audio.readPCM { pcm in
                var i = 0
                while i < pcm.count {
                    let end = min(pcm.count, i + 512 - window.count)
                    window.append(contentsOf: pcm[i..<end])
                    if window.count == 512 { try feed() }
                    i = end
                }
            }
            if !window.isEmpty { try feed() }
            SherpaOnnxVoiceActivityDetectorFlush(vad)
            try drain()
        }
        try Task.checkCancellation()
        progress(1)
        return .recognized(segments, language: language, source: "local-sensevoice")
    }

    /// SenseVoice 事件标签是否代表语音。标签形如 `<|Speech|>` / `<|BGM|>` / `<|Speech|><|BGM|>`。
    /// nil 或空白标签时保守放行（老模型/无标签输出不误杀）。
    static func isSpeechEvent(_ event: String?) -> Bool {
        guard let event else { return true }
        let tag = event.trimmingCharacters(in: CharacterSet(charactersIn: "<|> \n\t")).lowercased()
        return tag.isEmpty || tag.contains("speech")
    }

    /// 配置结构中的字符串指针必须存活到 C 对象销毁。
    private final class CStringStorage {
        var pointers: [UnsafeMutablePointer<CChar>] = []
        func add(_ value: String) throws -> UnsafePointer<CChar> {
            guard let ptr = strdup(value) else { throw ASRError("本地转写内存不足") }
            pointers.append(ptr)
            return UnsafePointer(ptr)
        }
        deinit { pointers.forEach { free($0) } }
    }
}

import SherpaOnnxC
import XCTest

/// S0 冒烟硬指标：SenseVoice int8（与安卓同文件同 SHA-256）在模拟器/真机
/// 上对官方 zh.wav 出非空识别文本，并记录耗时/RTF 基线。
/// 资源：<repo>/TestResources/{SenseVoice/model.int8.onnx, tokens.txt, test.wav, silero_vad.onnx}
final class SherpaSmokeTests: XCTestCase {

    /// 安卓 LocalAsr.MODEL_SHA256 —— 模型文件逐字节一致
    static let modelSHA256 = "c71f0ce00bec95b07744e116345e33d8cbbe08cef896382cf907bf4b51a2cd51"

    var modelURL: URL { TestPaths.resources.appendingPathComponent("SenseVoice/model.int8.onnx") }
    var tokensURL: URL { TestPaths.resources.appendingPathComponent("SenseVoice/tokens.txt") }
    var wavURL: URL { TestPaths.resources.appendingPathComponent("SenseVoice/test.wav") }
    var vadURL: URL { TestPaths.resources.appendingPathComponent("silero_vad.onnx") }

    func requireResources() throws -> ([Float], Int) {
        for f in [modelURL, tokensURL, wavURL] {
            if !FileManager.default.fileExists(atPath: f.path) {
                throw XCTSkip("缺少测试资源 \(f.path)（先跑 scripts/fetch-test-resources.sh）")
            }
        }
        let wav = try WavReader.read(wavURL)
        XCTAssertEqual(wav.sampleRate, 16_000, "SenseVoice 需要 16k 样音")
        return (wav.samples, wav.sampleRate)
    }

    /// C 字符串保活器（struct 字段赋值不像函数传参能自动转指针）
    final class CStrings {
        private var ptrs: [UnsafeMutablePointer<CChar>] = []
        func c(_ s: String) -> UnsafePointer<CChar> {
            let p = strdup(s)!
            ptrs.append(p)
            return UnsafePointer(p)
        }
        deinit { ptrs.forEach { free($0) } }
    }

    /// 校验模型与安卓资产逐字节一致（防下错版本）
    func testModelIntegrity() throws {
        guard FileManager.default.fileExists(atPath: modelURL.path) else {
            throw XCTSkip("模型未下载")
        }
        XCTAssertEqual(try Hash.sha256(modelURL), Self.modelSHA256,
                       "model.int8.onnx 与安卓 SHA-256 不一致")
    }

    private func makeRecognizerConfig(_ cs: CStrings, model: String, tokens: String,
                                      threads: Int) -> SherpaOnnxOfflineRecognizerConfig {
        var config = SherpaOnnxOfflineRecognizerConfig()
        config.model_config.sense_voice.model = cs.c(model)
        config.model_config.tokens = cs.c(tokens)
        config.model_config.sense_voice.language = cs.c("auto")
        config.model_config.sense_voice.use_itn = 1
        config.model_config.num_threads = Int32(threads)
        config.model_config.provider = cs.c("cpu")
        config.decoding_method = cs.c("greedy_search")
        return config
    }

    /// 直灌整段（无 VAD）：出文本 + 记录 RTF
    func testSenseVoiceDirect() throws {
        let (samples, rate) = try requireResources()
        let threads = min(4, max(2, ProcessInfo.processInfo.activeProcessorCount))
        let cs = CStrings()
        var config = makeRecognizerConfig(cs, model: modelURL.path, tokens: tokensURL.path,
                                          threads: threads)

        let rec = SherpaOnnxCreateOfflineRecognizer(&config)
        XCTAssertNotNil(rec, "识别器创建失败")
        defer { SherpaOnnxDestroyOfflineRecognizer(rec) }

        let stream = SherpaOnnxCreateOfflineStream(rec)
        defer { SherpaOnnxDestroyOfflineStream(stream) }

        let t0 = ContinuousClock.now
        samples.withUnsafeBufferPointer { buf in
            SherpaOnnxAcceptWaveformOffline(stream, Int32(rate), buf.baseAddress, Int32(buf.count))
        }
        SherpaOnnxDecodeOfflineStream(rec, stream)

        guard let result = SherpaOnnxGetOfflineStreamResult(stream) else {
            return XCTFail("无识别结果")
        }
        defer { SherpaOnnxDestroyOfflineRecognizerResult(result) }
        let text = String(cString: result.pointee.text)
        let elapsed = Double(t0.duration(to: .now).attoseconds) / 1e18
        let audioSec = Double(samples.count) / Double(rate)

        print("【S0 冒烟·直灌】threads=\(threads) 音频=\(String(format: "%.1f", audioSec))s " +
              "耗时=\(String(format: "%.2f", elapsed))s RTF=\(String(format: "%.3f", elapsed / audioSec))")
        print("【识别文本】\(text)")

        XCTAssertFalse(text.isEmpty, "识别文本为空")
        XCTAssertLessThan(elapsed, 120, "冒烟耗时异常（构建可能未优化）")
    }

    /// VAD 分段 + 逐段识别（安卓生产管线同款结构：Silero VAD → 分段 → SenseVoice）
    func testSenseVoiceWithVAD() throws {
        let (samples, rate) = try requireResources()
        guard FileManager.default.fileExists(atPath: vadURL.path) else {
            throw XCTSkip("silero_vad.onnx 缺失")
        }
        let cs = CStrings()
        var recConfig = makeRecognizerConfig(cs, model: modelURL.path, tokens: tokensURL.path,
                                             threads: 2)

        var vadConfig = SherpaOnnxVadModelConfig()
        vadConfig.silero_vad.model = cs.c(vadURL.path)
        vadConfig.silero_vad.threshold = 0.5
        vadConfig.silero_vad.min_silence_duration = 0.25
        vadConfig.silero_vad.min_speech_duration = 0.25
        vadConfig.silero_vad.max_speech_duration = 15
        vadConfig.silero_vad.window_size = 512
        vadConfig.sample_rate = Int32(rate)
        vadConfig.num_threads = 1
        vadConfig.provider = cs.c("cpu")

        let vad = SherpaOnnxCreateVoiceActivityDetector(&vadConfig, 30)
        XCTAssertNotNil(vad, "VAD 创建失败（检查 silero_vad.onnx）")
        defer { SherpaOnnxDestroyVoiceActivityDetector(vad) }

        let rec = SherpaOnnxCreateOfflineRecognizer(&recConfig)
        XCTAssertNotNil(rec)
        defer { SherpaOnnxDestroyOfflineRecognizer(rec) }

        var texts: [String] = []
        // 官方循环：Front 取段 → 处理 → DestroySpeechSegment → Pop 弹出
        func drain() {
            while SherpaOnnxVoiceActivityDetectorEmpty(vad) == 0 {
                guard let seg = SherpaOnnxVoiceActivityDetectorFront(vad) else { break }
                let stream = SherpaOnnxCreateOfflineStream(rec)
                SherpaOnnxAcceptWaveformOffline(stream, Int32(rate), seg.pointee.samples,
                                                seg.pointee.n)
                SherpaOnnxDecodeOfflineStream(rec, stream)
                if let r = SherpaOnnxGetOfflineStreamResult(stream) {
                    let t = String(cString: r.pointee.text)
                    if !t.isEmpty { texts.append(t) }
                    SherpaOnnxDestroyOfflineRecognizerResult(r)
                }
                SherpaOnnxDestroyOfflineStream(stream)
                SherpaOnnxDestroySpeechSegment(seg)
                SherpaOnnxVoiceActivityDetectorPop(vad)
            }
        }

        let t0 = ContinuousClock.now
        samples.withUnsafeBufferPointer { buf in
            var i = 0
            let chunk = 512
            while i < buf.count {
                let n = min(chunk, buf.count - i)
                SherpaOnnxVoiceActivityDetectorAcceptWaveform(vad,
                                                              buf.baseAddress!.advanced(by: i),
                                                              Int32(n))
                i += n
                drain()
            }
            SherpaOnnxVoiceActivityDetectorFlush(vad)
        }
        drain()
        let elapsed = Double(t0.duration(to: .now).attoseconds) / 1e18
        let audioSec = Double(samples.count) / Double(rate)
        let merged = texts.joined(separator: " ")

        print("【S0 冒烟·VAD】分段=\(texts.count) 音频=\(String(format: "%.1f", audioSec))s " +
              "耗时=\(String(format: "%.2f", elapsed))s RTF=\(String(format: "%.3f", elapsed / audioSec))")
        print("【VAD 文本】\(merged)")

        XCTAssertFalse(texts.isEmpty, "VAD 分段后无识别文本")
        XCTAssertLessThan(elapsed, 120)
    }
}

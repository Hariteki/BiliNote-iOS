import Foundation

struct NotePipeline: Sendable {
    typealias Report = @Sendable (NoteStage, Double, String, VideoInfo?) async -> Void
    private let api: BiliApi
    private let client: LLMClient
    let job: NoteJob
    let folder: URL
    let report: Report

    init(job: NoteJob, folder: URL, api: BiliApi = .shared, client: LLMClient? = nil, report: @escaping Report) {
        self.job = job
        self.folder = folder
        self.api = api
        self.client = client ?? LLMClient(provider: job.options.provider)
        self.report = report
    }

    struct Speech: Codable {
        var transcript: Transcript?
        var noAudio = false
    }

    static func run(_ job: NoteJob, in folder: URL, report: @escaping Report) async throws {
        guard job.options.provider.hasAPIKey, !job.options.provider.model.isEmpty else {
            throw BiliError.badInput("请先在设置中填写 API Key 并选择模型")
        }
        try await NotePipeline(job: job, folder: folder, report: report).process()
    }

    private func read<T: Decodable>(_ name: String) -> T? {
        guard let bytes = try? Data(contentsOf: folder.appending(path: name)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: bytes)
    }

    private func save(_ value: some Encodable, _ name: String) throws {
        try Task.checkCancellation()
        try JSONEncoder().encode(value).write(to: folder.appending(path: name), options: .atomic)
    }

    private func tick(_ stage: NoteStage, _ text: String, _ from: Double, _ to: Double) -> BiliDownload.Progress {
        { value in
            let fraction = from + (to - from) * max(0, min(value, 1))
            Task { await report(stage, fraction, text, nil) }
        }
    }

    private func transcribe(_ url: URL) async throws -> Transcript {
        let options = job.options
        let progress = tick(.transcribing, "正在转写语音", 0.3, 0.53)
        switch options.transcriber {
        case "local":
            return try await SenseVoiceASR.shared.transcribe(url, progress: progress)
        case "groq", "openai":
            let groq = options.transcriber == "groq"
            let service = LLMASR(provider: groq ? .groq : .openAI, apiKey: options.asrKey() ?? "",
                                 baseURL: groq ? nil : URL(string: options.asrBaseURL))
            return try await service.transcribe(url, progress: progress)
        case "bcut":
            return try await BCutASR().transcribe(url, progress: progress)
        default:
            throw BiliError.badInput("请选择转写服务")
        }
    }

    private func speech(_ details: VideoDetails, video: URL, audio: URL) async throws -> Speech {
        if let cached: Speech = read("speech.json") { return cached }
        if let subtitle = details.transcript { return Speech(transcript: subtitle) }
        do {
            if !FileManager.default.fileExists(atPath: audio.path) {
                if FileManager.default.fileExists(atPath: video.path) {
                    await report(.downloading, 0.22, "正在提取音轨", nil)
                    do { try await MediaKit.extractAudio(from: video, to: audio, progress: tick(.downloading, "正在提取音轨", 0.22, 0.3)) }
                    catch MediaKitError.noAudioTrack { return Speech(noAudio: true) }
                    catch { try Task.checkCancellation() }
                }
                if !FileManager.default.fileExists(atPath: audio.path) {
                    await report(.downloading, 0.23, "正在下载音频", nil)
                    try await BiliDownload(api: api).downloadAudio(details.info, to: audio,
                        progress: tick(.downloading, "正在下载音频", 0.23, 0.29))
                }
            }
            try Task.checkCancellation()
            await report(.transcribing, 0.3, "正在转写语音", nil)
            return Speech(transcript: try await transcribe(audio))
        } catch BiliError.noAudio { return Speech(noAudio: true) }
        catch MediaKitError.noAudioTrack { return Speech(noAudio: true) }
    }

    private func frames(from video: URL, visionOnly: Bool) async throws -> [URL] {
        let directory = folder.appending(path: "frames")
        let index = visionOnly ? "vision-frames.json" : "frames.json"
        if let names: [String] = read(index), !names.isEmpty {
            let urls = names.map { directory.appending(path: $0) }
            if urls.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) { return urls }
        }
        let options = job.options
        let progress = tick(.downloading, "正在提取关键画面", 0.6, 0.7)
        await report(.downloading, 0.6, "正在提取关键画面", nil)
        let urls = try await MediaKit.extractFrames(from: video, into: directory, intervalSec: options.interval,
                                                    cols: options.cols, rows: options.rows, visionOnly: visionOnly) { done, count in
            progress(Double(done) / Double(max(count, 1)))
        }
        try save(urls.map(\.lastPathComponent), index)
        return urls
    }

    func process() async throws {
        let fm = FileManager.default
        let note = folder.appending(path: "note.md")
        let video = folder.appending(path: "video.mp4")
        let audio = folder.appending(path: "audio.m4a")
        let prompt = job.options.effectivePrompt
        let wantsImages = prompt.formats.contains("screenshot")
        try Task.checkCancellation()
        await report(.parsing, 0.01, "正在解析视频与字幕", nil)
        let details: VideoDetails
        if let cached: VideoDetails = read("details.json") {
            // 旧版本无法区分无字幕与请求失败。仅未完成转写的任务需复查，并沿用原分 P 的 CID。
            if cached.transcript == nil, cached.subtitleChecked != true, !fm.fileExists(atPath: note.path),
               (read("speech.json") as Speech?) == nil {
                details = try await api.fetchDetails(cached.info)
                try save(details, "details.json")
            } else {
                details = cached
            }
        } else {
            details = try await api.fetchInfo(job.input)
            try save(details, "details.json")
        }
        let info = details.info
        await report(.parsing, 0.06, "已获取视频信息", info)
        if fm.fileExists(atPath: note.path) { return }
        if wantsImages && !fm.fileExists(atPath: video.path) {
            await report(.downloading, 0.07, "正在下载视频", nil)
            do {
                try await BiliDownload(api: api).downloadVideo(info, to: video,
                    progress: tick(.downloading, "正在下载视频", 0.07, 0.21))
            } catch {
                try Task.checkCancellation()
                let saved: Speech? = read("speech.json")
                guard details.transcript != nil || saved?.transcript != nil else { throw error }
            }
        }
        let voice = try await speech(details, video: video, audio: audio)
        try save(voice, "speech.json")
        let hasSegments = voice.transcript?.segments.contains {
            !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } ?? false
        let visionOnly = !hasSegments && (voice.transcript?.fullText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        if visionOnly && job.options.provider.textOnly == true {
            throw BiliError.badInput("没有可用的字幕或语音。请在设置中选择支持图片的模型，再到任务选项中点“使用当前模型与转写设置”后重试。")
        }
        if visionOnly && !fm.fileExists(atPath: video.path) {
            let message = voice.noAudio ? "视频没有音轨，正在下载画面" : "未识别到语音，正在下载画面"
            await report(.downloading, 0.54, message, nil)
            do {
                try await BiliDownload(api: api).downloadVideo(info, to: video,
                    progress: tick(.downloading, message, 0.54, 0.59))
            } catch {
                try Task.checkCancellation()
                let reason = voice.noAudio ? "该视频没有音轨" : "没有识别到字幕或语音内容"
                throw BiliError.network(reason + "，且画面下载失败，无法生成笔记。" + error.localizedDescription)
            }
        }
        let hasVideo = fm.fileExists(atPath: video.path)
        var images: [URL] = []
        if (wantsImages || visionOnly) && hasVideo { images = try await frames(from: video, visionOnly: visionOnly) }
        try Task.checkCancellation()
        await report(.summarizing, 0.71, "正在整理笔记", nil)
        let draft = try await client.summarize(info: info, transcript: voice.transcript, images: images,
            options: prompt, draftDirectory: folder.appending(path: "drafts")) { value, message in
            await report(.summarizing, 0.71 + value * 0.24, message, nil)
        }
        await report(.saving, 0.96, "正在保存笔记", nil)
        var screenshot: Postprocess.Screenshot?
        if wantsImages && hasVideo {
            let directory = folder.appending(path: "images")
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            screenshot = { seconds, index in
                let data = try await MediaKit.extractScreenshot(from: video, at: Double(seconds))
                try data.write(to: directory.appending(path: "\(index).jpg"), options: .atomic)
            }
        }
        let markdown = try await Postprocess.note(markdown: draft, sourceURL: info.webpageUrl, screenshot: screenshot)
        try Task.checkCancellation()
        try markdown.write(to: note, atomically: true, encoding: .utf8)
        // 笔记已原子写入，保留原文和插图，释放不再需要的视频和拼图。
        for file in [audio, video, folder.appending(path: "parts"), folder.appending(path: "frames"), folder.appending(path: "drafts")] {
            try? fm.removeItem(at: file)
        }
    }
}

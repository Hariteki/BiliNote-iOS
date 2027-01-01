import Foundation

enum NoteStage: String, Codable, Sendable {
    case pending = "PENDING", queued = "QUEUED", parsing = "PARSING", downloading = "DOWNLOADING"
    case transcribing = "TRANSCRIBING", summarizing = "SUMMARIZING", saving = "SAVING"
    case success = "SUCCESS", failed = "FAILED", paused = "PAUSED", systemPaused = "PAUSED_BY_SYSTEM"

    var active: Bool { [.parsing, .downloading, .transcribing, .summarizing, .saving].contains(self) }
    var label: String {
        switch self {
        case .pending: "待开始"
        case .queued: "排队中"
        case .parsing: "解析中"
        case .downloading: "处理媒体"
        case .transcribing: "转写中"
        case .summarizing: "生成笔记"
        case .saving: "保存中"
        case .success: "已完成"
        case .failed: "生成失败"
        case .paused: "已暂停"
        case .systemPaused: "系统已暂停，可从断点继续"
        }
    }
}

struct NoteJob: Codable, Identifiable, Sendable {
    var id = UUID()
    var created = Date()
    let input: String
    var options: NoteOptions
    var stage: NoteStage = .pending
    var fraction: Double = 0
    var message = ""
    var info: VideoInfo?
    /// 本次任务实际经过的活跃阶段（按经过顺序）。用于阶段可视化区分「已完成 / 跳过」。
    /// 旧任务没有该字段时为 nil，界面按「已越过的步骤都算完成」兜底。
    var doneStages: [NoteStage]?

    var title: String {
        if let title = info?.title, !title.isEmpty { return title }
        guard let url = URLComponents(string: input), url.path.hasPrefix("/video/"),
              let id = url.path.split(separator: "/").last else { return input }
        if let value = url.queryItems?.first(where: { $0.name == "p" })?.value, let page = Int(value), page > 1 {
            return "\(id) · 第 \(page) 集"
        }
        return String(id)
    }
    var directory: URL { MediaTransfers.root.appending(path: id.uuidString) }
    var canStart: Bool { [.pending, .failed, .paused, .systemPaused].contains(stage) }
}

extension NoteJob: Hashable {
    static func == (lhs: NoteJob, rhs: NoteJob) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

actor TaskEngine {
    typealias Work = @Sendable (NoteJob, URL, @escaping NotePipeline.Report) async throws -> Void
    typealias Observe = @Sendable (NoteJob) async -> Void
    static let shared = TaskEngine(widget: .live())
    private var widget: WidgetProgress?
    private let root: URL
    private let work: Work
    private var jobs: [NoteJob] = []
    private var running: (id: UUID, token: UUID, worker: Task<Void, Error>)?
    private var draining = false
    private var expired = false
    private var observers: [UUID: AsyncStream<[NoteJob]>.Continuation] = [:]
    private(set) var storageError: String?

    init(root: URL = MediaTransfers.root, widget: WidgetProgress? = nil, work: @escaping Work = NotePipeline.run) {
        self.root = root
        self.widget = widget
        self.work = work
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            for folder in try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
                guard UUID(uuidString: folder.lastPathComponent) != nil else { continue }
                do {
                    var job = try JSONDecoder().decode(NoteJob.self, from: Data(contentsOf: folder.appending(path: "task.json")))
                    guard job.id.uuidString == folder.lastPathComponent else { continue }
                    if job.stage.active {
                        job.stage = .queued
                        job.message = "将从上次的进度继续"
                    }
                    jobs.append(job)
                } catch { storageError = "部分任务记录无法读取，文件已保留" }
            }
            jobs.sort { $0.created < $1.created }
        } catch { storageError = "无法读取任务目录，请检查可用空间" }
        self.widget?.update(jobs)
    }

    func snapshot() -> [NoteJob] { jobs }

    func observe() -> AsyncStream<[NoteJob]> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<[NoteJob]>.makeStream(bufferingPolicy: .bufferingNewest(1))
        continuation.onTermination = { [weak self] _ in Task { await self?.detach(id) } }
        observers[id] = continuation
        continuation.yield(jobs)
        return stream
    }

    private func detach(_ id: UUID) { observers[id] = nil }
    private func publish() {
        widget?.update(jobs)
        for observer in observers.values { observer.yield(jobs) }
    }

    private func directory(_ id: UUID) -> URL { root.appending(path: id.uuidString) }

    private func write(_ job: NoteJob) throws {
        let data = try JSONEncoder().encode(job)
        try data.write(to: directory(job.id).appending(path: "task.json"), options: .atomic)
    }

    private func checkpoint(_ index: Int) {
        do { try write(jobs[index]) }
        catch {
            storageError = "任务保存失败，请检查可用空间"
            jobs[index].stage = .failed
            jobs[index].message = storageError ?? ""
            if running?.id == jobs[index].id { running?.worker.cancel() }
        }
        publish()
    }

    @discardableResult
    func enqueue(_ inputs: [String], options: NoteOptions) throws -> [UUID] {
        var added: [UUID] = []
        defer { publish() }
        var existing = Set<BiliApi.VideoKey>()
        for job in jobs where job.stage != .success && job.stage != .failed {
            existing.insert(BiliApi.videoKey(job.input))
            if let info = job.info {
                let part = BiliApi.partNumber(info.webpageUrl)
                existing.insert(.init(id: info.bvid, part: part))
                if info.aid > 0 { existing.insert(.init(id: "av\(info.aid)", part: part)) }
            }
        }
        let normalized = inputs.map(BiliApi.normalizeInputUrl)
        guard normalized.allSatisfy(BiliApi.accepts) else {
            throw BiliError.badInput("请输入 B 站视频链接、BV 号或 av 号")
        }
        for input in normalized {
            guard existing.insert(BiliApi.videoKey(input)).inserted else { continue }
            let job = NoteJob(input: input, options: options)
            let folder = directory(job.id)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            do { try write(job) }
            catch {
                try? FileManager.default.removeItem(at: folder)
                throw error
            }
            jobs.append(job)
            added.append(job.id)
        }
        return added
    }

    func schedule(_ ids: Set<UUID>) {
        for i in jobs.indices where ids.contains(jobs[i].id) && jobs[i].canStart {
            jobs[i].stage = .queued
            jobs[i].fraction = 0
            jobs[i].message = ""
            checkpoint(i)
        }
    }

    func edit(_ id: UUID, options: NoteOptions) async throws {
        if let current = running, current.id == id {
            guard current.worker.isCancelled else { throw BiliError.badInput("请先暂停任务") }
            _ = await current.worker.result
        }
        guard let i = jobs.firstIndex(where: { $0.id == id }), jobs[i].canStart else { throw BiliError.badInput("任务状态已改变，请刷新后重试") }
        let previous = jobs[i].options
        if previous.transcriber != options.transcriber || previous.asrBaseURL != options.asrBaseURL {
            let artifact = directory(id).appending(path: "speech.json")
            if FileManager.default.fileExists(atPath: artifact.path) { try FileManager.default.removeItem(at: artifact) }
        }
        if previous.interval != options.interval || previous.cols != options.cols || previous.rows != options.rows {
            for name in ["frames.json", "vision-frames.json"] {
                let artifact = directory(id).appending(path: name)
                if FileManager.default.fileExists(atPath: artifact.path) { try FileManager.default.removeItem(at: artifact) }
            }
        }
        jobs[i].options = options
        checkpoint(i)
    }

    func pause(_ id: UUID, system: Bool = false) {
        guard let i = jobs.firstIndex(where: { $0.id == id }), jobs[i].stage.active || jobs[i].stage == .queued else { return }
        jobs[i].stage = system ? .systemPaused : .paused
        jobs[i].message = ""
        if running?.id == id { running?.worker.cancel() }
        checkpoint(i)
    }

    func expire() {
        expired = true
        if let id = running?.id { pause(id, system: true) }
    }

    func remove(_ ids: Set<UUID>) async throws {
        for id in ids {
            if let current = running, current.id == id {
                pause(id)
                _ = await current.worker.result
            }
            guard let i = jobs.firstIndex(where: { $0.id == id }) else { continue }
            try FileManager.default.removeItem(at: directory(id))
            jobs.remove(at: i)
            publish()
        }
    }

    private func update(_ id: UUID, token: UUID, stage: NoteStage, fraction: Double, message: String,
                        info: VideoInfo?, notify: Observe) async {
        guard running?.token == token, running?.worker.isCancelled == false,
              let i = jobs.firstIndex(where: { $0.id == id }), jobs[i].stage.active,
              fraction.isFinite, fraction >= jobs[i].fraction else { return }
        var changed = jobs[i].stage != stage || jobs[i].message != message || info != nil
        if stage.active {
            if jobs[i].doneStages == nil { jobs[i].doneStages = [] }
            if jobs[i].doneStages?.last != stage {
                // 转写为空会回到媒体阶段。暂停和失败时，最后一项必须是最近活动的阶段。
                jobs[i].doneStages?.removeAll { $0 == stage }
                jobs[i].doneStages?.append(stage)
                changed = true
            }
        }
        if !changed && fraction - jobs[i].fraction < 0.001 { return }
        jobs[i].stage = stage
        jobs[i].message = message
        jobs[i].fraction = fraction
        if let info { jobs[i].info = info }
        if changed { checkpoint(i) } else { publish() }
        await notify(jobs[i])
    }

    /// 同时只允许一条管线。暂停或删除时先等待旧工作退出，再交给下一条。
    @discardableResult
    func drain(notify: @escaping Observe = { _ in }) async -> Bool {
        guard !draining else { return false }
        draining = true
        expired = false
        defer { draining = false }
        var success = true
        while !expired, let i = jobs.firstIndex(where: { $0.stage == .queued }) {
            jobs[i].stage = .parsing
            jobs[i].message = "正在读取任务"
            jobs[i].fraction = 0
            checkpoint(i)
            guard jobs[i].stage == .parsing else { success = false; continue }
            let job = jobs[i], token = UUID(), dir = directory(job.id)
            let worker = Task {
                try await work(job, dir) { stage, fraction, text, info in
                    await self.update(job.id, token: token, stage: stage, fraction: fraction,
                                      message: text, info: info, notify: notify)
                }
            }
            running = (job.id, token, worker)
            let result = await worker.result
            running = nil
            guard let index = jobs.firstIndex(where: { $0.id == job.id }) else { continue }
            if jobs[index].stage == .failed { success = false }
            guard jobs[index].stage.active, !worker.isCancelled else { continue }
            switch result {
            case .success:
                jobs[index].stage = .success
                jobs[index].fraction = 1
                jobs[index].message = ""
            case .failure(let error):
                jobs[index].stage = .failed
                jobs[index].message = error.localizedDescription
                success = false
            }
            checkpoint(index)
            if jobs[index].stage == .failed { success = false }
            await notify(jobs[index])
        }
        return success && !expired
    }
}

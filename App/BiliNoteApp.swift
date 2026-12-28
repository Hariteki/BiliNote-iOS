import SwiftUI

@main
struct BiliNoteApp: App {
    @UIApplicationDelegateAdaptor(ProcessGuard.self) private var background
    @State private var settings = AppSettings()
    @State private var library = NoteLibrary()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(settings)
                .environment(library)
                .preferredColorScheme(settings.colorScheme)
                .task { await library.listen() }
                .onChange(of: phase, initial: true) { _, value in
                    Task {
                        if value == .active { await ProcessGuard.restoreForeground() }
                        if value == .background { await ProcessGuard.scheduleNightIfNeeded() }
                    }
                }
        }
    }
}

enum AppTab: Hashable {
    case notes, create, favorites, settings
}

struct RootView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(NoteLibrary.self) private var library
    @State private var tab: AppTab = .notes
    @State private var openedNote: NoteJob?
    @State private var showSetup = false

    var body: some View {
        @Bindable var library = library
        TabView(selection: $tab) {
            Tab("生成", systemImage: "plus.circle", value: AppTab.create) {
                CreatePage(tab: $tab, configure: { tab = .settings }) { job in
                    library.clearCompleted()
                    openedNote = job
                    tab = .notes
                }
            }
            Tab("笔记", systemImage: "book", value: AppTab.notes) {
                NotesPage(tab: $tab, openedNote: $openedNote)
            }
            Tab("收藏", systemImage: "bookmark", value: AppTab.favorites) {
                FavoritesPage(tab: $tab, processed: Set(library.jobs.filter { $0.stage == .success }.compactMap { $0.info?.bvid }),
                              jobs: library.jobs) { inputs in
                    Task {
                        let outcome = await library.addAndStart(inputs, options: settings.options)
                        if outcome != .failed { tab = .create }
                    }
                }
            }
            Tab("设置", systemImage: "gearshape", value: AppTab.settings) {
                SettingsPage(tab: $tab)
            }
        }
        .onAppear { showSetup = !settings.onboarded }
        .sheet(isPresented: $showSetup) { OnboardingPage() }
        .alert("未能完成操作", isPresented: Binding(get: { library.problem != nil }, set: { if !$0 { library.problem = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(library.problem ?? "") }
        .sensoryFeedback(.impact, trigger: library.insertions)
        .sensoryFeedback(.success, trigger: library.completed)
        .sensoryFeedback(.error, trigger: library.failures)
    }
}

enum EnqueueOutcome: Equatable {
    case started
    case waitingForConfiguration
    case failed
}

@MainActor @Observable
final class NoteLibrary {
    // 显式 access/withMutation（手写 @Observable 展开）：宏生成的观察在真机上未触发 SwiftUI 重绘，
    // 导致任务运行中队列卡一直停在「待开始」、不显示阶段/进度/暂停（Phase A 回归，v0.3.5 修复，DeepFlow 真机 4/4）。
    @ObservationIgnored private var _jobs: [NoteJob] = []
    private(set) var jobs: [NoteJob] {
        get {
            access(keyPath: \.jobs)
            return _jobs
        }
        set {
            withMutation(keyPath: \.jobs) { _jobs = newValue }
        }
    }
    private(set) var insertions = 0
    private(set) var completed = 0
    private(set) var failures = 0
    /// 最近一次由运行中转为成功的任务（供「笔记已生成 · 查看」胶囊与 Tab 圆点）。
    var completedJob: NoteJob?
    var problem: String?
    /// 已经向用户展示过的存储错误：用户点掉提示后不因队列后续刷新而反复弹出。
    @ObservationIgnored private var reportedStorageError: String?
    private let engine: TaskEngine

    init(engine: TaskEngine = .shared) { self.engine = engine }

    func listen() async {
        for await snapshot in await engine.observe() {
            let active = Set(jobs.filter { $0.stage.active || $0.stage == .queued }.map(\.id))
            for job in snapshot where active.contains(job.id) {
                if job.stage == .success {
                    completed += 1
                    completedJob = job
                }
                if job.stage == .failed { failures += 1 }
            }
            jobs = snapshot
            if let error = await engine.storageError, reportedStorageError != error {
                reportedStorageError = error
                problem = error
            }
        }
    }

    func clearCompleted() { completedJob = nil }

    func add(_ inputs: [String], options: NoteOptions) async -> Bool {
        do {
            let ids = try await engine.enqueue(inputs, options: options)
            if ids.isEmpty { problem = "视频已在识别队列中"; return false }
            insertions += 1
            return true
        } catch { problem = error.localizedDescription; return false }
    }

    /// 入队即开始：已配置模型与密钥时立刻调度；否则保留「待开始」并返回 `.waitingForConfiguration`。
    @discardableResult
    func addAndStart(_ inputs: [String], options: NoteOptions) async -> EnqueueOutcome {
        do {
            let ids = try await engine.enqueue(inputs, options: options)
            if ids.isEmpty { problem = "视频已在识别队列中"; return .failed }
            insertions += 1
            let configured = !options.provider.model.isEmpty && options.provider.hasAPIKey
            guard configured else { return .waitingForConfiguration }
            let snapshot = await engine.snapshot()
            let created = snapshot.filter { ids.contains($0.id) }
            start(created, defaults: options)
            return .started
        } catch {
            problem = error.localizedDescription
            return .failed
        }
    }

    func start(_ items: [NoteJob], defaults: NoteOptions) {
        let ready = items.filter(\.canStart)
        guard !ready.isEmpty else { return }
        Task {
            do {
                for job in ready {
                    var options = job.options
                    if options.provider.model.isEmpty || !options.provider.hasAPIKey {
                        guard defaults.provider.hasAPIKey, !defaults.provider.model.isEmpty else {
                            throw BiliError.badInput("请先在设置中配置 AI 模型，再开始生成。")
                        }
                        guard options.provider.model.isEmpty || options.provider.baseURL == defaults.provider.baseURL else {
                            throw BiliError.badInput("该任务原用的模型服务缺少 API Key，请在任务选项中更新。")
                        }
                        options.provider = defaults.provider
                        try await engine.edit(job.id, options: options)
                    }
                }
                let ids = Set(ready.map(\.id))
                await engine.schedule(ids)
                do {
                    try await ProcessGuard.submit(ids: ids, immediate: ids.count == 1)
                } catch {
                    for id in ids { await engine.pause(id) }
                    throw error
                }
            } catch { problem = error.localizedDescription }
        }
    }

    func pause(_ id: UUID) {
        Task { await engine.pause(id) }
    }

    func remove(_ ids: Set<UUID>) {
        Task {
            do { try await engine.remove(ids) }
            catch { problem = error.localizedDescription }
        }
    }
}

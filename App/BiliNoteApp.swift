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

enum AppTab { case create, history, favorites, settings }

struct RootView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(NoteLibrary.self) private var library
    @State private var tab: AppTab = .create
    @State private var showSetup = false

    var body: some View {
        @Bindable var library = library
        TabView(selection: $tab) {
            Tab("生成", systemImage: "square.and.pencil", value: AppTab.create) {
                CreatePage { tab = .settings }
            }
            Tab("历史", systemImage: "clock", value: AppTab.history) {
                HistoryPage()
            }
            Tab("收藏", systemImage: "folder", value: AppTab.favorites) {
                FavoritesPage(processed: Set(library.jobs.filter { $0.stage == .success }.compactMap { $0.info?.bvid })) { inputs in
                    Task {
                        if await library.add(inputs, options: settings.options) { tab = .create }
                    }
                }
            }
            Tab("设置", systemImage: "gearshape", value: AppTab.settings) { SettingsPage() }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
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

@MainActor @Observable
final class NoteLibrary {
    private(set) var jobs: [NoteJob] = []
    private(set) var insertions = 0
    private(set) var completed = 0
    private(set) var failures = 0
    var problem: String?
    private let engine: TaskEngine

    init(engine: TaskEngine = .shared) { self.engine = engine }

    func listen() async {
        for await snapshot in await engine.observe() {
            let active = Set(jobs.filter { $0.stage.active || $0.stage == .queued }.map(\.id))
            for job in snapshot where active.contains(job.id) {
                if job.stage == .success { completed += 1 }
                if job.stage == .failed { failures += 1 }
            }
            jobs = snapshot
            if let error = await engine.storageError, problem != error { problem = error }
        }
    }

    func add(_ inputs: [String], options: NoteOptions) async -> Bool {
        do {
            let ids = try await engine.enqueue(inputs, options: options)
            if ids.isEmpty { problem = "视频已在识别队列中"; return false }
            insertions += 1
            return true
        } catch { problem = error.localizedDescription; return false }
    }

    func start(_ items: [NoteJob], defaults: NoteOptions) {
        let ready = items.filter(\.canStart)
        guard let first = ready.first else { return }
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
                    try await ProcessGuard.submit(title: first.title, immediate: ids.count == 1)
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

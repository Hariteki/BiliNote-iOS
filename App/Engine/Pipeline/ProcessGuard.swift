import BackgroundTasks
import UIKit
import UserNotifications

@MainActor
final class ProcessGuard: NSObject, UIApplicationDelegate {
    /// 持续后台任务的标识符必须按 `<bundle>.<context>.<唯一后缀>` 动态生成（Info.plist 用 `.*` 通配）。
    private static let continuedPrefix = "com.hariteki.bilinote.continuedProcessingTask."
    private static let nightID = "com.hariteki.bilinote.nightRunner"
    private static var active: BGTask?
    /// 本批需要处理的任务（入口提交 + 运行中追加），用于计算灵动岛的总进度。
    private static var batch: Set<UUID> = []
    private static var lastSubtitle = ""
    private static var submitted = false
    private static var draining = false

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        #if !targetEnvironment(simulator)
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.nightID, using: .main) { task in
            MainActor.assumeIsolated { Self.handle(task) }
        }
        #endif
        return true
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        switch identifier {
        case MediaTransfers.identifier: MediaTransfers.handleBackgroundEvents(completionHandler)
        case ASRModelStore.backgroundIdentifier: ASRModelStore.handleBackgroundEvents(completionHandler)
        default: completionHandler()
        }
    }

    private static func handle(_ task: BGTask) {
        if task.identifier.hasPrefix(continuedPrefix) { submitted = false }
        // 已有任务在跑时不再叠加新的系统活动：把进度补满后以成功收尾
        // （传 false 或让进度停在中间，系统会把活动留在灵动岛上显示失败并叠成计数）
        guard !draining else {
            if let continued = task as? BGContinuedProcessingTask {
                continued.progress.totalUnitCount = 1000
                continued.progress.completedUnitCount = 1000
            }
            task.setTaskCompleted(success: true)
            return
        }
        active = task
        lastSubtitle = ""
        if let continued = task as? BGContinuedProcessingTask {
            continued.progress.totalUnitCount = 1000
        }
        task.expirationHandler = {
            finishExpiredTask()
        }
        startDrain()
    }

    /// 系统过期（用户取消 / 系统到期）回调。必须在回调里同步收尾系统任务：
    /// 放到异步任务里再调 setTaskCompleted，系统会把实时活动留在灵动岛上显示「失败」且一直不消失。
    private static func finishExpiredTask() {
        if let continued = active as? BGContinuedProcessingTask {
            continued.progress.completedUnitCount = 1000
            continued.updateTitle("哔哩笔记", subtitle: "已暂停")
        }
        active?.setTaskCompleted(success: true)
        active = nil
        submitted = false
        Task { @MainActor in
            await TaskEngine.shared.expire()
            await scheduleNightIfNeeded()
        }
    }

    /// 由前台「开始」提交一次，队列内的任务复用这次系统执行机会。
    /// 系统实时活动（灵动岛 / 锁屏）只展示整批任务的「总进度」，不展示单个任务的标题或阶段。
    static func submit(ids: Set<UUID>, immediate: Bool) async throws {
        if draining || submitted { batch.formUnion(ids) } else { batch = ids }
        guard !draining, !submitted else { return }
        #if targetEnvironment(simulator)
        startDrain()
        #else
        // BGContinuedProcessingTask 要求每个作业使用唯一的任务标识符：提交前按通配模式动态注册。
        let identifier = continuedPrefix + String(UUID().uuidString.prefix(8)).lowercased()
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            MainActor.assumeIsolated { Self.handle(task) }
        }
        guard registered else { throw BiliError.badInput("无法注册后台任务，请检查系统设置") }
        lastSubtitle = "总进度 0%"
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: "哔哩笔记", subtitle: lastSubtitle)
        request.strategy = immediate ? .fail : .queue
        submitted = true
        do {
            try await schedule(request)
        } catch {
            submitted = false
            throw BiliError.network("系统暂时无法开始任务，请稍后重试。\(error.localizedDescription)")
        }
        #endif
    }

    private static func schedule(_ request: BGTaskRequest) async throws {
        if #available(iOS 27, *) {
            try await BGTaskScheduler.shared.submitTaskRequest(request)
        } else {
            try BGTaskScheduler.shared.submit(request)
        }
    }

    static func restoreForeground() async {
        // 重开恢复已由用户开始的任务。只在新的用户手势中提交连续后台请求。
        guard !draining, !submitted, await TaskEngine.shared.snapshot().contains(where: { $0.stage == .queued }) else { return }
        startDrain()
    }

    static func scheduleNightIfNeeded() async {
        #if !targetEnvironment(simulator)
        guard await TaskEngine.shared.snapshot().contains(where: { $0.stage.active || $0.stage == .queued }) else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: nightID)
            return
        }
        let request = BGProcessingTaskRequest(identifier: nightID)
        request.requiresExternalPower = true
        request.requiresNetworkConnectivity = true
        try? await schedule(request)
        #endif
    }

    private static func startDrain() {
        guard !draining else { return }
        draining = true
        Task {
            let success = await TaskEngine.shared.drain { job in
                await ProcessGuard.report(job)
            }
            if let continued = active as? BGContinuedProcessingTask {
                // 无论成功、失败还是系统过期：都必须先把进度推到 100% 收尾，再 setTaskCompleted(success: true)。
                // 进度停在中间就结束，系统会把这条实时活动留在灵动岛上（紧凑样式：图标 + 计数），一直不消失并叠成「+N」。
                continued.progress.completedUnitCount = 1000
                if success {
                    continued.updateTitle("哔哩笔记", subtitle: "总进度 100%")
                } else {
                    // 任务失败：不用 success:false 收尾，系统活动按结束处理
                    // 任务状态已由 TaskEngine 落盘（失败原因）
                    continued.updateTitle("哔哩笔记", subtitle: "已结束")
                }
            }
            active?.setTaskCompleted(success: true)
            active = nil
            submitted = false
            draining = false
            await scheduleNightIfNeeded()
        }
    }

    private static func report(_ job: NoteJob) async {
        if let continued = active as? BGContinuedProcessingTask {
            let snapshot = await TaskEngine.shared.snapshot()
            // 总进度：本批所有任务的平均完成度（成功/失败按已完成计，运行/排队按 fraction 计；运行中追加的任务并入本批，已删除的剔除）
            batch.formUnion(snapshot.filter { $0.stage.active || $0.stage == .queued }.map(\.id))
            batch.formIntersection(Set(snapshot.map(\.id)))
            let total = max(batch.count, 1)
            var done = 0.0
            for item in snapshot where batch.contains(item.id) {
                switch item.stage {
                case .success, .failed: done += 1
                default: done += item.fraction.isFinite ? min(max(item.fraction, 0), 1) : 0
                }
            }
            let fraction = min(1, done / Double(total))
            let progress = continued.progress
            progress.completedUnitCount = max(progress.completedUnitCount, min(Int64(fraction * 1000), 999))
            let subtitle = "总进度 \(Int((fraction * 100).rounded(.down)))%"
            if subtitle != lastSubtitle {
                lastSubtitle = subtitle
                continued.updateTitle("哔哩笔记", subtitle: subtitle)
            }
        }
        guard job.stage == .success || job.stage == .failed, UIApplication.shared.applicationState != .active else { return }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard [.authorized, .provisional].contains(settings.authorizationStatus) else { return }
        let content = UNMutableNotificationContent()
        content.title = job.stage == .success ? "笔记已生成" : "生成失败"
        content.body = String((job.title + (job.message.isEmpty ? "" : " · " + job.message)).prefix(160))
        content.sound = .default
        try? await center.add(UNNotificationRequest(identifier: job.id.uuidString, content: content, trigger: nil))
    }
}

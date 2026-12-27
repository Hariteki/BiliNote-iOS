import BackgroundTasks
import UIKit
import UserNotifications

@MainActor
final class ProcessGuard: NSObject, UIApplicationDelegate {
    private static let continuedID = "com.hariteki.bilinote.continuedProcessingTask.batch"
    private static let nightID = "com.hariteki.bilinote.nightRunner"
    private static var active: BGTask?
    private static var progressJob: UUID?
    private static var initialUnits: Int64 = 0
    private static var jobUnits: Int64 = 0
    private static var submitted = false
    private static var draining = false
    private static var available = false

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        #if !targetEnvironment(simulator)
        let scheduler = BGTaskScheduler.shared
        Self.available = scheduler.register(forTaskWithIdentifier: Self.continuedID, using: .main) { task in
            MainActor.assumeIsolated { Self.handle(task) }
        }
        scheduler.register(forTaskWithIdentifier: Self.nightID, using: .main) { task in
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
        if task.identifier == continuedID { submitted = false }
        guard !draining else { task.setTaskCompleted(success: false); return }
        active = task
        progressJob = nil
        if let continued = task as? BGContinuedProcessingTask {
            continued.progress.totalUnitCount = 1000
        }
        task.expirationHandler = {
            Task { @MainActor in
                await TaskEngine.shared.expire()
                await scheduleNightIfNeeded()
            }
        }
        startDrain()
    }

    /// 由前台「开始」提交一次，队列内的任务复用这次系统执行机会。
    static func submit(title: String, immediate: Bool) async throws {
        guard !draining, !submitted else { return }
        #if targetEnvironment(simulator)
        startDrain()
        #else
        guard available else { throw BiliError.badInput("无法注册后台任务，请检查系统设置") }
        let request = BGContinuedProcessingTaskRequest(identifier: continuedID, title: title, subtitle: "正在准备笔记")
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
            if success, let continued = active as? BGContinuedProcessingTask {
                continued.progress.completedUnitCount = 1000
            }
            active?.setTaskCompleted(success: success)
            active = nil
            draining = false
            await scheduleNightIfNeeded()
        }
    }

    private static func report(_ job: NoteJob) async {
        if let continued = active as? BGContinuedProcessingTask {
            let progress = continued.progress
            if progressJob != job.id {
                let waiting = await TaskEngine.shared.snapshot().filter { $0.stage == .queued }.count
                progressJob = job.id
                initialUnits = progress.completedUnitCount
                jobUnits = max(1, (1000 - initialUnits) / Int64(waiting + 1))
            }
            let value = initialUnits + Int64(Double(jobUnits) * job.fraction)
            progress.completedUnitCount = max(progress.completedUnitCount, min(value, 999))
            continued.updateTitle(job.title, subtitle: job.message.isEmpty ? job.stage.label : job.message)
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

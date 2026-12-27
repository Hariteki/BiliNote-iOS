import Foundation
import WidgetKit

/// 由 TaskEngine 串行调用。系统实时活动使用 BGTask 的逐段进度，桌面只需最近的快照。
struct WidgetProgress: Sendable {
    private let file: URL
    private let reload: @Sendable () -> Void
    private var current: UUID?
    private var last: ProgressSnapshot?
    private var lastReload = Date.distantPast

    static func live() -> Self? {
        guard let file = ProgressSnapshot.fileURL else { return nil }
        return Self(file: file) {
            WidgetCenter.shared.reloadTimelines(ofKind: ProgressSnapshot.kind)
        }
    }

    init(file: URL, reload: @escaping @Sendable () -> Void) {
        self.file = file
        self.reload = reload
        last = ProgressSnapshot.read(from: file)
    }

    mutating func update(_ jobs: [NoteJob], now: Date = .now) {
        let active = jobs.first { $0.stage.active } ?? jobs.first { $0.stage == .queued }
        guard let job = active ?? jobs.first(where: { $0.id == current }) else {
            // 删除任务后清掉旧状态，重启时不把中断前的进度误报为正在执行。
            guard last != nil else { return }
            do { try FileManager.default.removeItem(at: file) }
            catch where FileManager.default.fileExists(atPath: file.path) { return }
            catch {}
            current = nil
            last = nil
            reload()
            return
        }
        let percent = job.fraction.isFinite ? Int(min(1, max(0, job.fraction)) * 100) : 0
        let stage = job.stage == .systemPaused ? "系统已暂停" : job.stage.label
        let snapshot = ProgressSnapshot(stage: stage, percent: percent, isActive: active != nil, date: now)
        let changed = current != job.id || last?.stage != snapshot.stage
        if !changed, let last, last.percent / 5 == percent / 5 && now.timeIntervalSince(last.date) < 60 { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(snapshot)
            try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch { return } // 组件不可用时仍可在应用内继续处理任务。
        current = job.id
        last = snapshot
        if changed || now.timeIntervalSince(lastReload) >= 60 {
            lastReload = now
            reload()
        }
    }
}

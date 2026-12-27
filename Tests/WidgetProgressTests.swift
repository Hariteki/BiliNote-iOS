import Foundation
import Synchronization
import XCTest
@testable import BiliNote

final class WidgetProgressTests: XCTestCase, @unchecked Sendable {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private var file: URL { folder.appending(path: "progress.json") }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    func testAppGroupConfiguredForApp() throws {
        let url = try XCTUnwrap(ProgressSnapshot.fileURL)
        let fm = FileManager.default
        let directory = url.deletingLastPathComponent()
        // 真机沙盒会拒绝 App Group 这类跨沙盒路径的 access() 检查（isWritableFile 恒为 false），
        // 所以以真实写入探针文件为准。
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let probe = directory.appending(path: "probe-\(UUID().uuidString).txt")
        defer { try? fm.removeItem(at: probe) }
        try Data("ok".utf8).write(to: probe, options: .atomic)
        XCTAssertEqual(try Data(contentsOf: probe), Data("ok".utf8))
    }

    func testStageSnapshotsOnlyExposeProgressAndLimitReloads() throws {
        let events = Mutex(0)
        var widget = WidgetProgress(file: file) { events.withLock { $0 += 1 } }
        var job = NoteJob(input: "https://example.org/private", options: .init())
        job.stage = .transcribing
        job.message = "private details"
        job.fraction = 0.32
        let time = Date(timeIntervalSince1970: 1_800_000_000)
        widget.update([job], now: time)
        let first = try XCTUnwrap(ProgressSnapshot.read(from: file))
        XCTAssertEqual(first, ProgressSnapshot(stage: "转写中", percent: 32, isActive: true, date: time))
        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertEqual(Set(raw.keys), ["stage", "percent", "isActive", "date"])
        job.fraction = 0.33
        widget.update([job], now: time.addingTimeInterval(1))
        XCTAssertEqual(ProgressSnapshot.read(from: file), first)
        job.fraction = 0.52
        widget.update([job], now: time.addingTimeInterval(2))
        XCTAssertEqual(ProgressSnapshot.read(from: file)?.percent, 52)
        XCTAssertEqual(events.withLock { $0 }, 1)
        job.stage = .systemPaused
        widget.update([job], now: time.addingTimeInterval(3))
        XCTAssertEqual(ProgressSnapshot.read(from: file)?.isActive, false)
        XCTAssertEqual(ProgressSnapshot.read(from: file)?.stage, "系统已暂停")
        XCTAssertEqual(events.withLock { $0 }, 2)
        widget.update([])
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testFinishingAndDeletingQueueUpdatesWidget() async throws {
        let engine = TaskEngine(root: folder, widget: .init(file: file, reload: {})) { _, _, report in
            await report(.summarizing, 0.8, "正在总结", nil)
        }
        let ids = try await engine.enqueue(["av1", "av2"], options: .init())
        XCTAssertNil(ProgressSnapshot.read(from: file))
        await engine.schedule(Set(ids))
        XCTAssertEqual(ProgressSnapshot.read(from: file)?.stage, NoteStage.queued.label)
        await engine.drain()
        let final = try XCTUnwrap(ProgressSnapshot.read(from: file))
        XCTAssertEqual(final.percent, 100)
        XCTAssertFalse(final.isActive)
        XCTAssertEqual(final.stage, NoteStage.success.label)
        try await engine.remove(Set(ids))
        XCTAssertNil(ProgressSnapshot.read(from: file))
    }
}

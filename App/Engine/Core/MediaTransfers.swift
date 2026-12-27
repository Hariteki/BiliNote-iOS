import Foundation
import Synchronization

/// 媒体下载不使用登录 Cookie。后台会话只保存任务目录相对路径，沙盒根目录变化也能接收成品。
final class MediaTransfers: NSObject, URLSessionDownloadDelegate {
    static let identifier = "com.hariteki.bilinote.media"
    private static let delegate = MediaTransfers()
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.background(withIdentifier: identifier)
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 90
        configuration.timeoutIntervalForResource = 3600
        return URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }()

    private struct Pending: Sendable {
        let file: URL
        let progress: BiliDownload.Progress
        let result: CheckedContinuation<Void, Error>
    }
    private let pending = Mutex<[Int: Pending]>([:])
    @MainActor private static var completion: (() -> Void)?

    @MainActor static func handleBackgroundEvents(_ handler: @escaping () -> Void) {
        completion = handler
        _ = session
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in
            let handler = Self.completion
            Self.completion = nil
            handler?()
        }
    }

    static let root = URL.applicationSupportDirectory.appending(path: "Pipeline", directoryHint: .isDirectory)

    static func download(_ request: URLRequest, to file: URL, progress: @escaping BiliDownload.Progress) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let prefix = root.standardizedFileURL.path + "/"
        let path = file.standardizedFileURL.path
        let relative = path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : nil
        if let relative {
            // 应用被回收后原下载仍由系统持有，等待它交付，避免启动第二份。
            while let task = await session.allTasks.first(where: { $0.taskDescription == relative }) {
                try await withTaskCancellationHandler {
                    if task.countOfBytesExpectedToReceive > 0 {
                        progress(Double(task.countOfBytesReceived) / Double(task.countOfBytesExpectedToReceive))
                    }
                    try await Task.sleep(for: .milliseconds(250))
                } onCancel: { task.cancel() }
            }
            if fm.fileExists(atPath: path) { progress(1); return }
        }

        let task = session.downloadTask(with: request)
        task.taskDescription = relative
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                delegate.pending.withLock {
                    $0[task.taskIdentifier] = Pending(file: file, progress: progress, result: continuation)
                }
                if Task.isCancelled {
                    task.cancel()
                    delegate.finish(task, .failure(CancellationError()))
                } else { task.resume() }
            }
        } onCancel: {
            task.cancel()
        }
    }

    private func finish(_ task: URLSessionTask, _ result: Result<Void, Error>) {
        let entry = pending.withLock { $0.removeValue(forKey: task.taskIdentifier) }
        entry?.result.resume(with: result)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite total: Int64) {
        guard total > 0 else { return }
        let entry = pending.withLock { $0[downloadTask.taskIdentifier] }
        entry?.progress(min(1, Double(totalBytesWritten) / Double(total)))
    }

    static func accept(_ temporary: URL, response: HTTPURLResponse?, target: URL) throws {
        guard let response, response.statusCode == 200 else {
            throw BiliError.network("下载失败 HTTP \(response?.statusCode ?? 0)")
        }
        let size = try temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        let expected = response.expectedContentLength
        guard size >= 1000, expected <= 0 || expected == Int64(size),
              !["text/html", "application/json"].contains(response.mimeType ?? "") else {
            throw BiliError.network("下载内容过小或不完整")
        }
        let fm = FileManager.default
        guard fm.fileExists(atPath: target.deletingLastPathComponent().path) else { throw CancellationError() }
        if fm.fileExists(atPath: target.path) {
            _ = try fm.replaceItemAt(target, withItemAt: temporary)
        } else { try fm.moveItem(at: temporary, to: target) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        do {
            let entry = pending.withLock { $0[downloadTask.taskIdentifier] }
            let file: URL
            if let entry { file = entry.file }
            else if let path = downloadTask.taskDescription, !path.contains("..") {
                file = Self.root.appending(path: path)
            } else { return }
            try Self.accept(location, response: downloadTask.response as? HTTPURLResponse, target: file)
            entry?.progress(1)
            finish(downloadTask, .success(()))
        } catch { finish(downloadTask, .failure(error)) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(task, .failure(error)) }
    }
}

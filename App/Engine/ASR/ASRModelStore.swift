import CryptoKit
import Foundation
import Synchronization

/// 下载文件先校验再替换。词表先下载，使模型的大文件任务在应用被系统回收后仍可独立完成。
actor ASRModelStore {
    static let backgroundIdentifier = "com.hariteki.bilinote.sensevoice"
    static let shared = ASRModelStore(
        directory: URL.applicationSupportDirectory.appending(path: "SenseVoice", directoryHint: .isDirectory),
        vad: Bundle.main.url(forResource: "silero_vad", withExtension: "onnx")
    )
    private static let mirrors = [
        "https://modelscope.cn/models/poloniumrock/SenseVoiceSmallOnnx/resolve/master/",
        "https://hf-mirror.com/csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17/resolve/main/",
        "https://huggingface.co/csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17/resolve/main/"
    ]
    private static let total = ModelFile.model.bytes + ModelFile.tokens.bytes
    @MainActor private static var backgroundCompletion: (() -> Void)?

    @MainActor static func handleBackgroundEvents(_ completion: @escaping () -> Void) {
        backgroundCompletion = completion
        _ = shared.session
    }

    @MainActor fileprivate static func finishBackgroundEvents() {
        let completion = backgroundCompletion
        backgroundCompletion = nil
        completion?()
    }

    struct Files: Sendable {
        let model: URL
        let tokens: URL
        let vad: URL
    }
    private let directory: URL
    private let vad: URL?
    private let transfers: ModelTransfers
    private let session: URLSession
    private var busy = false

    init(directory: URL, vad: URL?, configuration: URLSessionConfiguration? = nil) {
        self.directory = directory
        self.vad = vad
        let delegate = ModelTransfers(directory: directory)
        transfers = delegate
        let config = configuration ?? .background(withIdentifier: Self.backgroundIdentifier)
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 1800
        session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }

    deinit { session.finishTasksAndInvalidate() }

    func isInstalled() -> Bool {
        guard let vad, ModelFile.vad.hasExpectedSize(vad) else { return false }
        return ModelFile.downloads.allSatisfy { $0.hasExpectedSize(directory.appending(path: $0.name)) }
    }

    func install(progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        try acquire()
        defer { busy = false }
        guard let vad, try ModelFile.vad.matches(vad) else {
            throw ASRError("语音分段资源缺失或损坏，请重新安装应用")
        }
        var folder = directory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var options = URLResourceValues()
        options.isExcludedFromBackup = true
        try folder.setResourceValues(options)

        try await transfers.waitForExistingDownloads(in: session) { bytes in
            progress(min(0.99, Double(bytes) / Double(Self.total)))
        }
        var finished: Int64 = 0
        for file in ModelFile.downloads {
            try Task.checkCancellation()
            let target = directory.appending(path: file.name)
            if try !file.matches(target) {
                let base = finished
                var error: Error?
                for mirror in Self.mirrors {
                    try Task.checkCancellation()
                    guard let url = URL(string: mirror + file.name) else { continue }
                    do {
                        try await transfers.download(url, file, session: session) { bytes in
                            progress(min(0.99, Double(base + bytes) / Double(Self.total)))
                        }
                        error = nil
                        break
                    } catch let failure {
                        try Task.checkCancellation()
                        error = failure
                    }
                }
                if let error { throw ASRError("模型下载失败：\(error.localizedDescription)") }
            }
            finished += file.bytes
            progress(Double(finished) / Double(Self.total))
        }
    }

    func remove() async throws {
        try acquire()
        defer { busy = false }
        guard await session.allTasks.isEmpty else { throw ASRError("正在下载模型，请稍后再删除") }
        for file in ModelFile.downloads {
            let target = directory.appending(path: file.name)
            for url in [target, target.appendingPathExtension("resume")] where FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
        }
    }

    func withFiles<T: Sendable>(_ body: sending (Files) async throws -> T) async throws -> T {
        try acquire()
        defer { busy = false }
        guard let vad, isInstalled() else { throw ASRError("请先在设置中下载本地转写模型（约 228 MB）") }
        let model = directory.appending(path: ModelFile.model.name)
        let tokens = directory.appending(path: ModelFile.tokens.name)
        guard try ModelFile.model.matches(model), try ModelFile.tokens.matches(tokens), try ModelFile.vad.matches(vad) else {
            throw ASRError("本地转写模型校验失败，请重新下载")
        }
        return try await body(Files(model: model, tokens: tokens, vad: vad))
    }

    private func acquire() throws {
        try Task.checkCancellation()
        guard !busy else { throw ASRError("模型正在使用，请稍后重试") }
        busy = true
    }
}

struct ModelFile: Sendable {
    let name: String
    let bytes: Int64
    let digest: String
    static let tokens = ModelFile(name: "tokens.txt", bytes: 315_894,
        digest: "f449eb28dc567533d7fa59be34e2abca8784f771850c78a47fb731a31429a1dc")
    static let model = ModelFile(name: "model.int8.onnx", bytes: 239_233_841,
        digest: "c71f0ce00bec95b07744e116345e33d8cbbe08cef896382cf907bf4b51a2cd51")
    static let vad = ModelFile(name: "silero_vad.onnx", bytes: 643_854,
        digest: "9e2449e1087496d8d4caba907f23e0bd3f78d91fa552479bb9c23ac09cbb1fd6")
    static let downloads = [tokens, model]

    func hasExpectedSize(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) == Int(bytes)
    }

    func matches(_ url: URL) throws -> Bool {
        guard hasExpectedSize(url) else { return false }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        var hash = SHA256()
        while let data = try input.read(upToCount: 1_048_576), !data.isEmpty {
            try Task.checkCancellation()
            hash.update(data: data)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined() == digest
    }
}

/// URLSession 的下载委托在系统重新启动应用时也会收到通知，此时无需内存中的 continuation。
final class ModelTransfers: NSObject, URLSessionDownloadDelegate {
    private let directory: URL
    private struct Pending {
        let continuation: CheckedContinuation<Void, Error>
        let progress: @Sendable (Int64) -> Void
    }
    private let pending = Mutex<[Int: Pending]>([:])
    init(directory: URL) { self.directory = directory }

    /// 系统重启应用后，旧任务已经没有原来的取消处理器。暂停时要同时停止实际传输。
    func waitForExistingDownloads(in session: URLSession, progress: @Sendable (Int64) -> Void) async throws {
        while let active = (await session.allTasks).compactMap({ $0 as? URLSessionDownloadTask }).first {
            let offset = active.taskDescription == ModelFile.model.name ? ModelFile.tokens.bytes : 0
            progress(offset + active.countOfBytesReceived)
            do {
                try await Task.sleep(for: .milliseconds(300))
            } catch {
                saveResumeData(await active.cancelByProducingResumeData(), for: active)
                throw error
            }
        }
    }

    func download(_ url: URL, _ file: ModelFile, session: URLSession,
                  progress: @escaping @Sendable (Int64) -> Void) async throws {
        let resume = directory.appending(path: file.name).appendingPathExtension("resume")
        let task: URLSessionDownloadTask
        if let state = try? JSONDecoder().decode(Resume.self, from: Data(contentsOf: resume)), state.url == url {
            task = session.downloadTask(withResumeData: state.data)
            try? FileManager.default.removeItem(at: resume)
        } else {
            task = session.downloadTask(with: url)
        }
        task.taskDescription = file.name
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pending.withLock { $0[task.taskIdentifier] = Pending(continuation: continuation, progress: progress) }
                if Task.isCancelled {
                    task.cancel()
                    let entry = pending.withLock { $0.removeValue(forKey: task.taskIdentifier) }
                    entry?.continuation.resume(throwing: CancellationError())
                } else { task.resume() }
            }
        } onCancel: {
            task.cancel { data in
                if let data { try? Resume(url: url, data: data).save(to: resume) }
            }
        }
    }

    private struct Resume: Codable {
        let url: URL
        let data: Data
        func save(to file: URL) throws { try JSONEncoder().encode(self).write(to: file, options: .atomic) }
    }

    private func saveResumeData(_ data: Data?, for task: URLSessionTask) {
        guard let data, let url = task.originalRequest?.url,
              let file = ModelFile.downloads.first(where: { $0.name == task.taskDescription }) else { return }
        try? Resume(url: url, data: data).save(to: directory.appending(path: file.name).appendingPathExtension("resume"))
    }

    func urlSession(_ session: URLSession, downloadTask task: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let callback = pending.withLock { $0[task.taskIdentifier]?.progress }
        callback?(totalBytesWritten)
    }

    func urlSession(_ session: URLSession, downloadTask task: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        let request = pending.withLock { $0.removeValue(forKey: task.taskIdentifier) }
        do {
            guard let file = ModelFile.downloads.first(where: { $0.name == task.taskDescription }),
                  let response = task.response as? HTTPURLResponse, [200, 206].contains(response.statusCode) else {
                throw ASRError("模型下载源返回无效响应")
            }
            guard try file.matches(location) else { throw ASRError("模型大小或 SHA-256 校验失败") }
            let fm = FileManager.default
            let target = directory.appending(path: file.name)
            if fm.fileExists(atPath: target.path) {
                _ = try fm.replaceItemAt(target, withItemAt: location)
            } else {
                try fm.moveItem(at: location, to: target)
            }
            try? fm.removeItem(at: target.appendingPathExtension("resume"))
            request?.continuation.resume()
        } catch {
            request?.continuation.resume(throwing: error)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        saveResumeData((error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data, for: task)
        let request = pending.withLock { $0.removeValue(forKey: task.taskIdentifier) }
        request?.continuation.resume(throwing: error)
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in ASRModelStore.finishBackgroundEvents() }
    }
}

import CryptoKit
import ImageIO
import SwiftUI

/// 任务只保存可复现的参数与服务地址，实际执行时按地址从钥匙串取凭据。
struct NoteOptions: Codable, Equatable, Sendable {
    var provider = LLMProvider(baseURL: "https://api.openai.com/v1", model: "", type: "openai")
    var prompt = PromptKit.Options(formats: [])
    var interval = 6
    var cols = 2
    var rows = 2
    var transcriber = "bcut"
    var asrBaseURL = "https://api.openai.com/v1"

    // 保留截图偏好，换回视觉模型后自动恢复。
    var effectivePrompt: PromptKit.Options {
        var result = prompt
        if provider.textOnly == true { result.formats.removeAll { $0 == "screenshot" } }
        return result
    }

    var asrAccount: String {
        get throws {
            guard transcriber == "openai" || transcriber == "groq" else { throw LLMError("此转写方式无需 API Key") }
            let url = transcriber == "groq" ? "https://api.groq.com/openai/v1" : asrBaseURL
            let endpoint = try LLMProvider(baseURL: url, model: "").endpoint
            return "asr.\(transcriber).\(endpoint.absoluteString)"
        }
    }

    func asrKey() -> String? {
        guard let account = try? asrAccount, let value = Keychain.read(account) else { return nil }
        return String(data: value, encoding: .utf8)
    }

    func saveASRKey(_ value: String) throws {
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty && !key.contains(where: \.isNewline) else { throw LLMError("请填写有效的转写 API Key") }
        guard try Keychain.write(Data(key.utf8), asrAccount) else { throw LLMError("无法保存转写 API Key") }
    }

    func deleteASRKey() throws {
        guard try Keychain.delete(asrAccount) else { throw LLMError("无法删除转写 API Key") }
    }
}

@MainActor @Observable
final class AppSettings {
    private let defaults: UserDefaults
    var options: NoteOptions {
        didSet {
            if let data = try? JSONEncoder().encode(options) { defaults.set(data, forKey: "noteOptions") }
        }
    }
    var colorScheme: ColorScheme? {
        didSet { defaults.set(colorScheme == .dark ? "dark" : colorScheme == .light ? "light" : "system", forKey: "theme") }
    }
    var onboarded: Bool {
        didSet { defaults.set(onboarded, forKey: "onboarded") }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        options = defaults.data(forKey: "noteOptions")
            .flatMap { try? JSONDecoder().decode(NoteOptions.self, from: $0) } ?? NoteOptions()
        switch defaults.string(forKey: "theme") {
        case "light": colorScheme = .light
        case "dark": colorScheme = .dark
        default: colorScheme = nil
        }
        onboarded = defaults.bool(forKey: "onboarded")
    }
}

actor NoteCache {
    static let shared = NoteCache(root: .cachesDirectory)
    private let folder: URL
    private let limit = 4
    private var active = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var inflight: [String: Task<UIImage?, Never>] = [:]

    /// 封面专用会话：独立于 API 会话，10 秒超时，不携带 Cookie。
    nonisolated static let imageSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 20
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        return URLSession(configuration: config)
    }()

    init(root: URL) {
        folder = root.appending(path: "BiliNote", directoryHint: .isDirectory)
    }

    /// 只缓存列表/头图尺寸的封面（行 360px，头图 720px）。
    /// 行尺寸沿用旧缓存文件名 `digest.jpg`，其余为 `digest-maxPixel.jpg`。
    /// 默认会话带并发上限 4 与同 URL 去重；传入自定义 session（测试）时直接请求。
    func thumbnail(_ address: String, maxPixel: Int = 360, session: URLSession? = nil) async throws -> UIImage? {
        guard let url = URL(string: address), url.scheme == "https" else { return nil }
        let pixel = max(120, min(maxPixel, 1440))
        if let session {
            return await fetch(address, url, pixel, session)
        }
        let key = "\(address)|\(pixel)"
        if let task = inflight[key] { return await task.value }
        let task = Task<UIImage?, Never> { [weak self] in
            guard let self else { return nil }
            return await self.fetch(address, url, pixel, Self.imageSession)
        }
        inflight[key] = task
        let value = await task.value
        inflight[key] = nil
        return value
    }

    private func fetch(_ address: String, _ url: URL, _ maxPixel: Int, _ session: URLSession) async -> UIImage? {
        await acquire()
        defer { release() }
        guard !Task.isCancelled else { return nil }
        let digest = SHA256.hash(data: Data(address.utf8)).map { String(format: "%02x", $0) }.joined()
        let file = folder.appending(path: maxPixel == 360 ? digest + ".jpg" : "\(digest)-\(maxPixel).jpg")
        if let cached = UIImage(contentsOfFile: file.path) { return cached }
        do {
            let (data, response) = try await session.data(from: url)
            try Task.checkCancellation()
            let sizing: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
                kCGImageSourceCreateThumbnailWithTransform: true
            ]
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, sizing as CFDictionary) else { return nil }
            let image = UIImage(cgImage: thumb)
            if let bytes = image.jpegData(compressionQuality: 0.83) {
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try? bytes.write(to: file, options: .atomic)
            }
            return image
        } catch { return nil }
    }

    private func acquire() async {
        if active < limit { active += 1; return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waiters.append(continuation)
        }
    }

    private func release() {
        if waiters.isEmpty {
            active = max(0, active - 1)
        } else {
            // 名额直接交还给下一位等待者，active 保持不变
            waiters.removeFirst().resume()
        }
    }

    func size() throws -> Int64 {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
        var bytes: Int64 = 0
        while let url = files?.nextObject() as? URL {
            try Task.checkCancellation()
            let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if values.isRegularFile == true { bytes += Int64(values.fileSize ?? 0) }
        }
        return bytes
    }

    func clear() throws {
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        try FileManager.default.removeItem(at: folder)
    }
}

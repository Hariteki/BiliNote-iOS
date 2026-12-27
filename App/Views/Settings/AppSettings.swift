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

    init(root: URL) {
        folder = root.appending(path: "BiliNote", directoryHint: .isDirectory)
    }

    /// 只缓存列表尺寸的封面。缩略图被系统回收后，下次显示时再生成。
    func thumbnail(_ address: String, session: URLSession = HttpKit.apiSession) async throws -> UIImage? {
        guard let url = URL(string: address), url.scheme == "https" else { return nil }
        let digest = SHA256.hash(data: Data(address.utf8)).map { String(format: "%02x", $0) }.joined()
        let file = folder.appending(path: digest + ".jpg")
        if let cached = UIImage(contentsOfFile: file.path) { return cached }
        let (data, response) = try await session.data(from: url)
        try Task.checkCancellation()
        let sizing: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 360,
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

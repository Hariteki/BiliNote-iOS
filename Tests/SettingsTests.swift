import SwiftUI
import XCTest
@testable import BiliNote

@MainActor
final class SettingsTests: XCTestCase {
    private func isolatedDefaults() throws -> UserDefaults {
        let name = "SettingsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        return defaults
    }

    func testInitialOptionsAndRelaunch() throws {
        let defaults = try isolatedDefaults()
        let settings = AppSettings(defaults: defaults)
        XCTAssertFalse(settings.onboarded)
        XCTAssertNil(settings.colorScheme)
        XCTAssertEqual(settings.options.transcriber, "bcut")
        XCTAssertEqual(settings.options.interval, 6)
        XCTAssertEqual(settings.options.rows, 2)
        XCTAssertEqual(settings.options.cols, 2)
        XCTAssertTrue(settings.options.prompt.formats.isEmpty)
        settings.options.provider = LLMProvider(baseURL: "http://localhost:8000/v1", model: "model", textOnly: true)
        settings.options.prompt.formats.append("screenshot")
        settings.options.prompt.extras = "列出参考材料"
        settings.options.transcriber = "local"
        settings.options.interval = 17
        settings.colorScheme = .dark
        settings.onboarded = true

        let restored = AppSettings(defaults: defaults)
        XCTAssertEqual(restored.options, settings.options)
        XCTAssertTrue(restored.options.effectivePrompt.formats.isEmpty)
        restored.options.provider.textOnly = nil
        XCTAssertEqual(restored.options.effectivePrompt.formats, ["screenshot"])
        XCTAssertEqual(restored.colorScheme, .dark)
        XCTAssertTrue(restored.onboarded)
        restored.colorScheme = .light
        XCTAssertEqual(AppSettings(defaults: defaults).colorScheme, .light)
        restored.colorScheme = nil
        XCTAssertNil(AppSettings(defaults: defaults).colorScheme)
    }

    func testBrokenOptionsLeaveOnboardingAndThemeIntact() throws {
        let defaults = try isolatedDefaults()
        defaults.set(Data("{...".utf8), forKey: "noteOptions")
        defaults.set("dark", forKey: "theme")
        defaults.set(true, forKey: "onboarded")
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.options, NoteOptions())
        XCTAssertEqual(settings.colorScheme, .dark)
        XCTAssertTrue(settings.onboarded)
    }

    func testASRAccountFollowsActualEndpoint() throws {
        var options = NoteOptions()
        XCTAssertThrowsError(try options.asrAccount)
        options.transcriber = "local"
        XCTAssertNil(options.asrKey())
        options.transcriber = "openai"
        let normal = try options.asrAccount
        options.asrBaseURL += "///"
        XCTAssertEqual(try options.asrAccount, normal)
        options.asrBaseURL = "https://example.invalid/v1"
        XCTAssertNotEqual(try options.asrAccount, normal)
        options.transcriber = "groq"
        let groq = try options.asrAccount
        options.asrBaseURL = "https://other.invalid/v1"
        XCTAssertEqual(try options.asrAccount, groq)
        XCTAssertNotEqual(groq, normal)
        options.transcriber = "openai"
        options.asrBaseURL = "https://invalid.example/v1?key=no"
        XCTAssertThrowsError(try options.asrAccount)
    }

    #if os(iOS)
    func testKeychainSeparationAndNoPlaintextInSettings() throws {
        // 随机测试地址，无网络请求，与用户的任何服务隔离。
        let endpoint = "https://\(UUID().uuidString.lowercased()).invalid/v1"
        var options = NoteOptions()
        options.provider = LLMProvider(baseURL: endpoint, model: "test")
        options.transcriber = "openai"
        options.asrBaseURL = endpoint
        defer {
            options.provider.deleteAPIKey()
            try? options.deleteASRKey()
        }

        let noteKey = UUID().uuidString, speechKey = UUID().uuidString
        try options.provider.saveAPIKey(noteKey)
        try options.saveASRKey(speechKey)
        XCTAssertEqual(options.provider.apiKey(), noteKey)
        XCTAssertEqual(options.asrKey(), speechKey)
        let defaults = try isolatedDefaults()
        AppSettings(defaults: defaults).options = options
        let data = try XCTUnwrap(defaults.data(forKey: "noteOptions"))
        let saved = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(saved.contains(noteKey))
        XCTAssertFalse(saved.contains(speechKey))
        var changed = options
        changed.provider.baseURL += "/other"
        changed.asrBaseURL += "/other"
        XCTAssertNil(changed.provider.apiKey())
        XCTAssertNil(changed.asrKey())
        try options.deleteASRKey()
        XCTAssertNil(options.asrKey())
        XCTAssertTrue(options.provider.hasAPIKey)
    }
    #endif

    func testClearingOnlyBiliNoteCache() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = NoteCache(root: root)
        let nested = root.appending(path: "BiliNote/frames", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let unrelated = root.appending(path: "transcript.json")
        try Data(repeating: 1, count: 7).write(to: unrelated)
        try Data(repeating: 2, count: 1234).write(to: nested.appending(path: "0.jpg"))
        let before = try await cache.size()
        XCTAssertEqual(before, 1234)
        try await cache.clear()
        try await cache.clear()
        let after = try await cache.size()
        XCTAssertEqual(after, 0)
        XCTAssertEqual(try Data(contentsOf: unrelated).count, 7)
    }
}

private final class CoverFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 800, height: 400)).image {
            UIColor.systemBlue.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 800, height: 400))
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200,
                            httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: image.jpegData(compressionQuality: 0.8)!)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

extension SettingsTests {
    func testThumbnailsCacheOnlyListSize() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CoverFixture.self]
        let session = URLSession(configuration: config)
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = NoteCache(root: root)
        let address = "https://example.invalid/cover.jpg"
        let image = try await cache.thumbnail(address, session: session)
        XCTAssertEqual(image?.size.width, 360)
        let bytes = try await cache.size()
        XCTAssertGreaterThan(bytes, 0)
        session.invalidateAndCancel()
        let cached = try await cache.thumbnail(address, session: session)
        XCTAssertEqual(cached?.size.height, 180)
        try await cache.clear()
        let after = try await cache.size()
        XCTAssertEqual(after, 0)
    }
}

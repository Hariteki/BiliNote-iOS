import SwiftUI
import XCTest
@testable import BiliNote

/// 用独立窗口和临时任务生成对照图，不读取用户的历史或登录信息。
/// 5 个页面 × 浅色 / 深色 / 超大字 = 15 张；启动时关闭动画与循环效果，保证截图为确定帧。
@MainActor
final class ScreenTests: XCTestCase {
    func testNotesAndSettingsAppearances() async throws {
        setenv("AURA_STATIC_UI", "1", 1)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let id = UUID().uuidString
        let root = URL.temporaryDirectory.appending(path: id)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        let settings = AppSettings(defaults: defaults)
        let engine = TaskEngine(root: root) { _, _, report in
            await report(.saving, 0.96, "正在保存", Self.video)
        }
        let library = NoteLibrary(engine: engine)
        let initial = try await engine.enqueue(["av1"], options: settings.options)
        await engine.schedule(Set(initial))
        await engine.drain()
        try await engine.enqueue(["av2"], options: settings.options)
        let listen = Task { await library.listen() }
        let window = UIWindow(windowScene: scene)
        defer {
            window.isHidden = true
            window.rootViewController = nil
            listen.cancel()
            defaults.removePersistentDomain(forName: id)
            try? FileManager.default.removeItem(at: root)
        }

        let note = NotePage(directory: root, info: Self.video, markdown: """
            ## 为什么会有潮汐
            月球与太阳的引力会影响海面的周期性变化。观测不同地点的潮位，可以比较**涨潮和落潮**的时间与高度——用 `潮差` 来描述最直观。

            > 「潮汐是海水的呼吸：白天与黑夜各涨落两次，周期约 12 小时 25 分。」

            ### 观测方法
            - 每小时记录一次水位
            - 标出当天的最高潮位和最低潮位

            ## 计算潮差
            $$H = h_{max} - h_{min}$$
            """, transcript: nil, noAudio: false, provider: settings.options.provider,
                       created: Date(), styleID: "minimal")
        let pages: [(String, AnyView)] = [
            ("notes", AnyView(NotesPage(tab: .constant(.notes), openedNote: .constant(nil)))),
            ("note", AnyView(NavigationStack { note })),
            ("settings", AnyView(SettingsPage(tab: .constant(.settings)))),
            ("favorites", AnyView(FavoritesPage(tab: .constant(.favorites), processed: [],
                                                 api: BiliApi(cookies: CookieStore(temporary: [:]))) { _ in })),
            ("create", AnyView(CreatePage(tab: .constant(.create), configure: {}, openNote: { _ in }))),
        ]
        for (name, page) in pages {
            for (style, appearance, size) in [("light", UIUserInterfaceStyle.light, DynamicTypeSize.large),
                                               ("dark", .dark, .large), ("large", .light, .accessibility2)] {
                let view = page.environment(library).environment(settings).dynamicTypeSize(size)
                let controller = UIHostingController(rootView: view)
                window.overrideUserInterfaceStyle = appearance
                window.rootViewController = controller
                window.isHidden = false
                try await Task.sleep(for: .milliseconds(420))
                window.layoutIfNeeded()
                XCTAssertEqual(controller.view.bounds.width, window.bounds.width, accuracy: 1)
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
                    XCTAssertTrue(window.drawHierarchy(in: window.bounds, afterScreenUpdates: true))
                }
                let attachment = XCTAttachment(image: image)
                attachment.name = "\(name)-\(style)"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
        XCTAssertEqual(library.jobs.map(\.stage), [.success, .pending])
    }

    nonisolated private static let video = VideoInfo(bvid: "BV1GJ411x7h7", aid: 1, cid: 2,
        title: "观察海岸线上的潮汐变化", desc: "", owner: "自然观察课", cover: "", duration: 485,
        tname: "科普", webpageUrl: "https://www.bilibili.com/video/av1")
}

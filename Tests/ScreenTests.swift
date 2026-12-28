import SwiftUI
import XCTest
@testable import BiliNote

/// 用独立窗口和临时任务生成对照图，不读取用户的历史或登录信息。
/// 8 个页面 × 浅色 / 深色 / 超大字 = 24 张；启动时关闭动画与循环效果，保证截图为确定帧。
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
        // 收藏夹内部视频列表样张：覆盖已处理 / 转写中 / 失败 / 已选中 / 排队中 / 普通行
        let favFolder = FavFolder(id: 1, fid: 1, title: "科普收藏夹", mediaCount: 6,
                                  cover: "", intro: "", isDefault: false)
        let favVideos: [FavVideo] = [
            .init(bvid: "BV1Aaaa11111", title: "观察海岸线上的潮汐变化：一次完整的自然观察课",
                  cover: "", duration: 485, aid: 11, upper: "自然观察课"),
            .init(bvid: "BV1Bbbb22222", title: "【4K】星空延时摄影与银河的十个夜晚",
                  cover: "", duration: 734, aid: 12, upper: "夜空摄影师"),
            .init(bvid: "BV1Cccc33333", title: "城市夜骑：霓虹灯下的街道漫游",
                  cover: "", duration: 312, aid: 13, upper: "街角骑士"),
            .init(bvid: "BV1Dddd44444", title: "十分钟看懂黑洞：从史瓦西半径到事件视界",
                  cover: "", duration: 623, aid: 14, upper: "物理小课堂"),
            .init(bvid: "BV1Eeee55555", title: "手工制作：春日便当的一百种摆法",
                  cover: "", duration: 268, aid: 15, upper: "便当研究所"),
            .init(bvid: "BV1Ffff66666", title: "极简工作台改造：让桌面只留下真正需要的东西",
                  cover: "", duration: 541, aid: 16, upper: "桌面整理局"),
        ]
        func favJob(_ bvid: String, _ title: String, _ stage: NoteStage, _ fraction: Double,
                    created: TimeInterval) -> NoteJob {
            var job = NoteJob(input: "https://www.bilibili.com/video/\(bvid)", options: NoteOptions())
            job.created = Date(timeIntervalSince1970: 1_700_000_000 + created)
            job.stage = stage
            job.fraction = fraction
            job.info = VideoInfo(bvid: bvid, aid: 1, cid: 1, title: title, desc: "", owner: "UP 主",
                                 cover: "", duration: 100, tname: "科普", webpageUrl: "")
            return job
        }
        let favJobs: [NoteJob] = [
            favJob("BV1Bbbb22222", "星空延时摄影", .transcribing, 0.42, created: 2),
            favJob("BV1Cccc33333", "城市夜骑", .failed, 0, created: 1),
            favJob("BV1Eeee55555", "春日便当", .queued, 0, created: 3),
        ]
        let favPage = FavoriteVideosPage(folder: favFolder, processed: ["BV1Aaaa11111"], jobs: favJobs,
                                         preview: favVideos, selection: ["BV1Dddd44444"])
        let pages: [(String, AnyView)] = [
            ("notes", AnyView(NotesPage(tab: .constant(.notes), openedNote: .constant(nil)))),
            ("notesedit", AnyView(NotesPage(tab: .constant(.notes), openedNote: .constant(nil), editing: true))),
            ("note", AnyView(NavigationStack { note })),
            ("settings", AnyView(SettingsPage(tab: .constant(.settings)))),
            ("favorites", AnyView(FavoritesPage(tab: .constant(.favorites), processed: [],
                                                 api: BiliApi(cookies: CookieStore(temporary: [:]))) { _ in })),
            ("favvideos", AnyView(NavigationStack { favPage })),
            ("noteloading", AnyView(NavigationStack { NoteLoadingView(job: Self.loadingSample) })),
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

    private static var loadingSample: NoteJob {
        var job = NoteJob(input: "https://www.bilibili.com/video/BV1GJ411x7h7", options: NoteOptions())
        job.info = video
        return job
    }
}

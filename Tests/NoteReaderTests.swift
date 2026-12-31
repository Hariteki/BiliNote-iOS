import SwiftUI
import XCTest
@testable import BiliNote

/// 新阅读引擎（Foundation Markdown 解析 + TextKit 单文本流 UITextView）：
/// 整篇笔记同一文本存储，原生跨段选择；验证结构、富文本元素与渲染截图。
@MainActor
final class NoteReaderTests: XCTestCase {
    private static let info = VideoInfo(
        bvid: "BV1GJ411x7h7", aid: 1, cid: 2,
        title: "观察海岸线上的潮汐变化", desc: "", owner: "自然观察课", cover: "",
        duration: 485, tname: "科普", webpageUrl: "https://www.bilibili.com/video/av1")

    private static let markdown = """
        ## 潮汐原理
        月球与太阳的引力会让海面周期性变化，**涨潮和落潮**可以用 `潮差` 衡量，公式 $H = h_{max} - h_{min}$ 很直观。

        第二段继续解释潮汐与月相的关系：大潮出现在朔望，小潮出现在上下弦。

        > 「潮汐是海水的呼吸：白天与黑夜各涨落两次，周期约 12 小时 25 分。」

        ### 观测方法
        - 每小时记录一次水位
        - 标出当天的最高潮位和最低潮位
          - 嵌套的一层
        - [x] 已完成任务
        - [ ] 未完成任务

        1. 第一步
        2. 第二步

        | 地点 | 潮差 |
        | --- | ---: |
        | 厦门 | 4.2 m |
        | 青岛 | 3.1 m |

        ```swift
        let tide = 1.2
        print(tide)
        ```

        $$H = h_{max} - h_{min}$$

        ![截图 03:42](/local-img/5)

        结尾段落，带一个[链接](https://example.com)。
        """

    private func makeDirectory() throws -> URL {
        let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir.appending(path: "images"), withIntermediateDirectories: true)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 720, height: 405)).image { ctx in
            let colors = [UIColor(hex: "#7BCEF4").cgColor, UIColor(hex: "#5392F9").cgColor,
                          UIColor(hex: "#8387FB").cgColor] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors,
                                      locations: [0, 0.5, 1])!
            ctx.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 720, y: 405), options: [])
        }
        try XCTUnwrap(image.jpegData(compressionQuality: 0.9)).write(to: dir.appending(path: "images/5.jpg"))
        return dir
    }

    private func makeInput(dir: URL, markdown: String = NoteReaderTests.markdown, base: CGFloat = 17, scheme: ColorScheme = .light,
                           noAudio: Bool = false) -> NoteReaderInput {
        NoteReaderInput(
            document: NoteDocument(markdown: markdown, directory: dir), info: Self.info, directory: dir, noAudio: noAudio,
            provider: LLMProvider(baseURL: "https://api.deepseek.com", model: "deepseek-chat"),
            created: Date(timeIntervalSince1970: 1_790_000_000), styleID: "minimal",
            width: 362, base: base, scheme: scheme, cover: nil)
    }

    func testSavedNoteKeepsOriginalModelAfterSettingsChange() async throws {
        let suite = "NoteReaderTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.options.provider.model = "current-chat-model"
        var job = NoteJob(input: "av1", options: .init())
        job.info = Self.info
        job.options.provider.model = "original-note-model"
        job.stage = .success
        try FileManager.default.createDirectory(at: job.directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: job.directory) }
        try "## 历史笔记".write(to: job.directory.appending(path: "note.md"), atomically: true, encoding: .utf8)

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let root = SavedNote(job: job).environment(settings).environment(NoteLibrary(engine: TaskEngine(root: job.directory)))
        window.rootViewController = UIHostingController(rootView: root)
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        for _ in 0..<40 {
            if Self.firstTextView(in: window)?.text.contains("历史笔记") == true { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let text = try XCTUnwrap(Self.firstTextView(in: window)?.text)
        XCTAssertTrue(text.contains("历史笔记"))
        XCTAssertTrue(text.contains("original-note-model"))
        XCTAssertFalse(text.contains("current-chat-model"))
    }

    func testSingleFlowAndAuraElements() throws {
        let dir = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let content = NoteReaderBuilder.make(makeInput(dir: dir))
        let plain = content.attributed.string

        // 标题 / 元信息 / 正文 / 落款都在同一份文本流里
        XCTAssertTrue(plain.contains("观察海岸线上的潮汐变化"))
        XCTAssertTrue(plain.contains("自然观察课 · 08:05 · 精简"))
        XCTAssertTrue(plain.contains("月球与太阳的引力"))
        XCTAssertTrue(plain.contains("第二段继续解释"))
        XCTAssertTrue(plain.contains("结尾段落"))
        XCTAssertTrue(plain.contains("deepseek-chat"))
        XCTAssertFalse(plain.contains("AURAINLINE"))
        XCTAssertFalse(plain.contains("aurashot"))
        XCTAssertFalse(plain.contains("auramath"))

        // 两个段落相邻且仅由换行分隔：同一段落流，可跨段拖选
        let ns = plain as NSString
        let p1 = ns.range(of: "月球与太阳的引力")
        let p2 = ns.range(of: "第二段继续解释")
        XCTAssertTrue(p1.location != NSNotFound && p2.location != NSNotFound && p1.location < p2.location)
        let between = ns.substring(with: NSRange(location: p1.location, length: p2.location - p1.location))
        XCTAssertTrue(between.contains("\n"))
        XCTAssertFalse(between.contains("\n\n"))

        // 章节锚点与目录同序，范围文本即标题
        XCTAssertEqual(content.headingRanges.count, 2)
        XCTAssertEqual(ns.substring(with: content.headingRanges[0]), "潮汐原理")
        XCTAssertEqual(ns.substring(with: content.headingRanges[1]), "观测方法")

        // 引用卡：圆角底板参数 + accentTint 底色
        let quote = ns.range(of: "潮汐是海水的呼吸")
        let quoteCard = content.attributed.attribute(auraCardAttribute, at: quote.location,
                                                      effectiveRange: nil) as? AuraCardStyle
        XCTAssertEqual(quoteCard?.background, UIColor(hex: "#3A58CF").withAlphaComponent(0.13))
        XCTAssertEqual(quoteCard?.radius, AuraRadius.inset)

        // 代码块：monospaced + sunken 圆角卡片
        let code = ns.range(of: "let tide = 1.2")
        let codeFont = content.attributed.attribute(.font, at: code.location, effectiveRange: nil) as? UIFont
        XCTAssertTrue(codeFont?.fontDescriptor.symbolicTraits.contains(.traitMonoSpace) == true)
        let codeCard = content.attributed.attribute(auraCardAttribute, at: code.location,
                                                     effectiveRange: nil) as? AuraCardStyle
        XCTAssertEqual(codeCard?.background, UIColor(hex: "#E4E9F4").resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)))

        // 表格单元格：NSTextTableBlock + 右对齐列
        let cell = ns.range(of: "4.2 m")
        let tableMark = content.attributed.attribute(auraTableAttribute, at: cell.location,
                                                      effectiveRange: nil) as? AuraTableStyle
        XCTAssertNotNil(tableMark)
        let cellStyle = content.attributed.attribute(.paragraphStyle, at: cell.location,
                                                      effectiveRange: nil) as? NSParagraphStyle
        XCTAssertTrue(cellStyle?.textBlocks.first is NSTextTableBlock)
        XCTAssertEqual(cellStyle?.alignment, .right)
        // 同一表头行各列段前距必须为 0，否则首列（唯一带段前距的单元格）会被向下推，表头上下错位
        let headLeft = ns.range(of: "地点")
        let headLeftStyle = content.attributed.attribute(.paragraphStyle, at: headLeft.location,
                                                         effectiveRange: nil) as? NSParagraphStyle
        XCTAssertEqual(headLeftStyle?.paragraphSpacingBefore, 0)
        XCTAssertEqual(cellStyle?.paragraphSpacingBefore, 0)

        // 行内公式、块公式、截图都转为附件；截图可点开画廊（bilinote://shot/5）
        var attachments = 0
        content.attributed.enumerateAttribute(.attachment, in: NSRange(location: 0, length: content.attributed.length)) { value, range, _ in
            if value is NSTextAttachment { attachments += 1 }
        }
        XCTAssertGreaterThanOrEqual(attachments, 4) // 头图 + 2 公式 + 1 截图
        let shot = ns.range(of: "截图 03:42")
        XCTAssertEqual(shot.location, NSNotFound) // 截图以附件呈现，不保留占位文字
        var shotLink = false
        content.attributed.enumerateAttribute(.link, in: NSRange(location: 0, length: content.attributed.length)) { value, _, _ in
            if let url = value as? URL, url.absoluteString == "bilinote://shot/5" { shotLink = true }
        }
        XCTAssertTrue(shotLink)
    }

    func testMixedHeadingsAndScreenshotShareReaderAnchors() throws {
        let dir = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let markdown = """
            标题
            ====

            ## **第一章**
            ~~~swift
            ## 代码注释
            ![示例](/local-img/0)
            ~~~~

            ![截图](/local-img/5)

            ## 第二章
            """.replacingOccurrences(of: "\n", with: "\r\n")
        let input = makeInput(dir: dir, markdown: markdown)
        let content = NoteReaderBuilder.make(input)
        let text = content.attributed.string as NSString
        let rendered = try content.headingRanges.map { range in
            let valid = try XCTUnwrap(Range(range, in: content.attributed.string))
            return String(content.attributed.string[valid])
        }
        XCTAssertEqual(rendered, ["标题", "第一章", "第二章"])
        XCTAssertEqual(rendered, input.document.outline.map(\.title))
        var shots = [String]()
        content.attributed.enumerateAttribute(.link, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            if let url = value as? URL, url.host == "shot" { shots.append(url.absoluteString) }
        }
        XCTAssertEqual(shots, ["bilinote://shot/5"])
    }

    func testTextViewSupportsCrossParagraphSelection() async throws {
        let dir = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let content = NoteReaderBuilder.make(makeInput(dir: dir))

        let view = NoteReaderTextView(content: content, jumpRequest: nil, animateJump: false,
                                      onOpenURL: { _ in }, onOpenVideo: {}, onOpenShot: { _ in })
        let controller = UIHostingController(rootView: view)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        try await Task.sleep(for: .milliseconds(400))
        window.layoutIfNeeded()
        let textView = try XCTUnwrap(Self.firstTextView(in: window))
        XCTAssertTrue(textView.isSelectable)
        XCTAssertFalse(textView.isEditable)
        XCTAssertEqual(textView.textStorage.length, content.attributed.length)

        let ns = textView.text as NSString
        let start = ns.range(of: "月球与太阳的引力")
        let end = ns.range(of: "第二段继续解释")
        let from = try XCTUnwrap(textView.position(from: textView.beginningOfDocument, offset: start.location))
        let to = try XCTUnwrap(textView.position(from: textView.beginningOfDocument,
                                                 offset: end.location + end.length))
        let range = try XCTUnwrap(textView.textRange(from: from, to: to))
        textView.selectedTextRange = range
        let selected = textView.text(in: range) ?? ""
        XCTAssertTrue(selected.contains("月球与太阳的引力"))
        XCTAssertTrue(selected.contains("第二段继续解释"))
        XCTAssertTrue(selected.contains("\n"))
    }

    func testNoAudioBannerRendersCard() throws {
        let dir = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let content = NoteReaderBuilder.make(makeInput(dir: dir, noAudio: true))
        let ns = content.attributed.string as NSString
        let banner = ns.range(of: "该视频没有声音，已根据画面生成笔记")
        XCTAssertNotEqual(banner.location, NSNotFound)
        let card = content.attributed.attribute(auraCardAttribute, at: banner.location,
                                                 effectiveRange: nil) as? AuraCardStyle
        XCTAssertNotNil(card)
        XCTAssertEqual(card?.radius, AuraRadius.small)
    }

    func testInternalLinksRouteToCallbacks() throws {
        let dir = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let content = NoteReaderBuilder.make(makeInput(dir: dir))
        var opened: URL?
        var video = false
        var shot: Int?
        let representable = NoteReaderTextView(content: content, jumpRequest: nil, animateJump: false,
                                               onOpenURL: { opened = $0 }, onOpenVideo: { video = true },
                                               onOpenShot: { shot = $0 })
        let coordinator = representable.makeCoordinator()
        let textView = UITextView()
        _ = coordinator.textView(textView, shouldInteractWith: URL(string: "https://example.com/note")!,
                                 in: NSRange(location: 0, length: 1), interaction: .invokeDefaultAction)
        XCTAssertEqual(opened?.absoluteString, "https://example.com/note")
        _ = coordinator.textView(textView, shouldInteractWith: URL(string: "bilinote://shot/5")!,
                                 in: NSRange(location: 0, length: 1), interaction: .invokeDefaultAction)
        XCTAssertEqual(shot, 5)
        _ = coordinator.textView(textView, shouldInteractWith: URL(string: "bilinote://video")!,
                                 in: NSRange(location: 0, length: 1), interaction: .invokeDefaultAction)
        XCTAssertTrue(video)
    }

    func testOutlineJumpScrollsToHeading() async throws {
        setenv("AURA_STATIC_UI", "1", 1)
        let dir = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let content = NoteReaderBuilder.make(makeInput(dir: dir))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let controller = UIHostingController(rootView: JumpHarness(content: content))
        window.rootViewController = controller
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        try await Task.sleep(for: .milliseconds(900))
        window.layoutIfNeeded()
        let textView = try XCTUnwrap(Self.firstTextView(in: window))
        let range = content.headingRanges[1]
        let glyphs = textView.layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let rect = textView.layoutManager.boundingRect(forGlyphRange: glyphs, in: textView.textContainer)
        let maxY = max(0, textView.contentSize.height - textView.bounds.height + textView.adjustedContentInset.bottom)
        let expected = min(max(0, rect.minY + textView.textContainerInset.top - 8), maxY)
        XCTAssertGreaterThan(textView.contentOffset.y, 100)
        XCTAssertEqual(textView.contentOffset.y, expected, accuracy: 2)
    }

    func testRenderedReaderScreenshots() async throws {
        setenv("AURA_STATIC_UI", "1", 1)
        let dir = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        let provider = LLMProvider(baseURL: "https://api.deepseek.com", model: "deepseek-chat")
        let root = ZStack {
            AuraBackground()
            NoteReaderView(document: NoteDocument(markdown: Self.markdown, directory: dir), info: Self.info, directory: dir, noAudio: false,
                           provider: provider, created: Date(timeIntervalSince1970: 1_790_000_000),
                           styleID: "minimal", jumpRequest: nil,
                           preview: .constant(nil))
        }
        let controller = UIHostingController(rootView: root)
        window.rootViewController = controller
        window.isHidden = false
        for (style, appearance) in [("light", UIUserInterfaceStyle.light), ("dark", UIUserInterfaceStyle.dark)] {
            window.overrideUserInterfaceStyle = appearance
            try await Task.sleep(for: .milliseconds(700))
            window.layoutIfNeeded()
            let textView = try XCTUnwrap(Self.firstTextView(in: window))
            textView.setContentOffset(CGPoint(x: 0, y: -textView.adjustedContentInset.top), animated: false)
            try await Task.sleep(for: .milliseconds(250))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            var topDrew = false
            let top = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
                topDrew = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            guard topDrew else {
                throw XCTSkip("设备锁屏或窗口不在前台，drawHierarchy 不可用，跳过截图")
            }
            let topAttachment = XCTAttachment(image: top)
            topAttachment.name = "reader-\(style)-top"
            topAttachment.lifetime = .keepAlways
            add(topAttachment)

            textView.layoutIfNeeded()
            textView.setContentOffset(CGPoint(x: 0, y: max(0, textView.contentSize.height - textView.bounds.height)),
                                      animated: false)
            try await Task.sleep(for: .milliseconds(250))
            var bottomDrew = false
            let bottom = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
                bottomDrew = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            guard bottomDrew else { continue }
            let bottomAttachment = XCTAttachment(image: bottom)
            bottomAttachment.name = "reader-\(style)-bottom"
            bottomAttachment.lifetime = .keepAlways
            add(bottomAttachment)
        }
    }

    private static func firstTextView(in view: UIView) -> UITextView? {
        if let text = view as? UITextView { return text }
        for child in view.subviews {
            if let found = firstTextView(in: child) { return found }
        }
        return nil
    }
}


private struct JumpHarness: View {
    let content: NoteReaderContent
    @State private var request: NoteJumpRequest?

    var body: some View {
        NoteReaderTextView(content: content, jumpRequest: request, animateJump: false,
                           onOpenURL: { _ in }, onOpenVideo: {}, onOpenShot: { _ in })
            .task {
                try? await Task.sleep(for: .milliseconds(400))
                request = NoteJumpRequest(heading: 1, serial: 1)
            }
    }
}


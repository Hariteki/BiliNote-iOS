import SwiftUI
import XCTest
@testable import BiliNote

/// 选择文本模式：整篇笔记在同一个 UITextView 文本流里，跨段选择 / 复制成为可能。
@MainActor
final class NoteSelectionTests: XCTestCase {
    private static let sample = """
        ## 为什么会有潮汐
        月球与太阳的引力会影响海面的周期性变化。观测不同地点的潮位，可以比较**涨潮和落潮**的时间与高度——用 `潮差` 来描述最直观。

        第二段继续说明：潮汐是海水的呼吸，白天与黑夜各涨落两次。

        > 「潮汐是海水的呼吸，周期约 12 小时 25 分。」

        - 每小时记录一次水位
        - 标出当天的最高潮位和最低潮位
          - 嵌套的一层

        1. 第一步
        2. 第二步

        ```swift
        let tide = 1.2
        print(tide)
        ```

        | 地点 | 潮差 |
        | --- | --- |
        | 厦门 | 4.2 m |
        | 青岛 | 3.1 m |

        ---
        $$H = h_{max} - h_{min}$$
        结尾段落，带一个[链接](https://example.com)。
        """

    func testMarkdownBecomesSingleFlow() {
        let text = NoteSelectionText.make(markdown: Self.sample, base: 17, scheme: .light)
        let plain = text.string
        XCTAssertFalse(plain.contains("$"))
        XCTAssertFalse(plain.contains("/*"))
        XCTAssertTrue(plain.contains("H = h_{max} - h_{min}"))
        let first = try! XCTUnwrap(plain.range(of: "月球与太阳"))
        let second = try! XCTUnwrap(plain.range(of: "第二段继续说明"))
        XCTAssertLessThan(first.lowerBound, second.lowerBound)
        // 两段之间必须有换行：同一文本流里是相邻段落，可直接跨段拖选
        let between = String(plain[first.lowerBound..<second.lowerBound])
        XCTAssertTrue(between.contains("\n"))
        XCTAssertTrue(plain.contains("厦门"))
        XCTAssertTrue(plain.contains("结尾段落"))

        // 标题字号 / 字重
        let heading = (plain as NSString).range(of: "为什么会有潮汐")
        let headingFont = text.attribute(.font, at: heading.location, effectiveRange: nil) as? UIFont
        XCTAssertEqual(headingFont?.pointSize ?? 0, 17 * 1.34, accuracy: 0.2)

        // 表格单元格带 NSTextTableBlock
        let cell = (plain as NSString).range(of: "厦门")
        let cellStyle = text.attribute(.paragraphStyle, at: cell.location, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertTrue(cellStyle?.textBlocks.contains(where: { $0 is NSTextTableBlock }) == true)

        // 引用块带底色
        let quote = (plain as NSString).range(of: "潮汐是海水的呼吸，周期")
        let quoteStyle = text.attribute(.paragraphStyle, at: quote.location, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertEqual(quoteStyle?.textBlocks.first?.backgroundColor, UIColor(hex: "#3A58CF").withAlphaComponent(0.13))
    }

    func testPreprocessKeepsCodeAndConvertsFormulas() {
        let source = """
            前 $a+b$ 后

            ```
            let s = "$100"
            ```

            ![截图](/local-img/3)

            $$x^2$$

            行内 `$z$` 保持。
            """
        let output = NoteSelectionText.preprocess(source)
        XCTAssertTrue(output.contains("`a+b`"))
        XCTAssertTrue(output.contains("let s = \"$100\""))
        XCTAssertTrue(output.contains("```latex\nx^2\n```"))
        XCTAssertTrue(output.contains("`$z$`"))
        XCTAssertFalse(output.contains("/local-img/3"))
    }

    func testRenderedSelectionSheet() async throws {
        setenv("AURA_STATIC_UI", "1", 1)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        let controller = UIHostingController(rootView: NoteSelectionSheet(markdown: Self.sample))
        window.rootViewController = controller
        for (name, appearance) in [("selection-light", UIUserInterfaceStyle.light), ("selection-dark", .dark)] {
            window.overrideUserInterfaceStyle = appearance
            window.isHidden = false
            try await Task.sleep(for: .milliseconds(500))
            window.layoutIfNeeded()
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
                XCTAssertTrue(window.drawHierarchy(in: window.bounds, afterScreenUpdates: true))
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}

import XCTest
@testable import BiliNote

/// 正文分块与目录锚点（大纲并入正文的纯逻辑测试）。
final class NoteDocumentTests: XCTestCase {
    private let folder = URL.temporaryDirectory

    func testOutlineContainsHeadingsOnlyWithBlockIDs() {
        let doc = NoteDocument(markdown: """
            开头的序言段落。

            # 一级标题
            正文一。

            ## 二级标题
            - 列表项不应进入目录
            - 第二条

            ### 三级标题
            | 表头 | 列 |
            | --- | --- |
            | a | b |
            """, directory: folder)

        XCTAssertEqual(doc.outline.map(\.title), ["一级标题", "二级标题", "三级标题"])
        XCTAssertEqual(doc.outline.map(\.level), [1, 2, 3])
        // 序言块 + 3 个章节块
        XCTAssertEqual(doc.blocks.count, 4)
        XCTAssertNil(doc.blocks[0].heading)
        for heading in doc.outline {
            let block = doc.blocks[heading.id]
            XCTAssertEqual(block.heading, heading, "目录锚点 id 必须指向以该标题开头的块")
            guard case .markdown(let source) = block.part else { return XCTFail("章节块应为 Markdown") }
            XCTAssertTrue(source.hasPrefix("#"), "章节块应以标题行开头")
        }
        XCTAssertEqual(doc.outlineDepths, [0, 1, 2])
    }

    func testHeadingInsideCodeFenceIsNotSplitOrListed() {
        let doc = NoteDocument(markdown: """
            ## 真标题

            介绍文字。

            ```bash
            # 这是注释，不是三/一级标题
            ## 也不是标题
            echo hi
            ```

            ```
            # 同样不是标题
            ```

            ~~~
            # 波浪围栏内部
            ~~~

            ### 围栏后的标题
            结束。
            """, directory: folder)

        XCTAssertEqual(doc.outline.map(\.title), ["真标题", "围栏后的标题"])
        XCTAssertEqual(doc.outline.map(\.level), [2, 3])
        XCTAssertEqual(doc.blocks.count, 2, "围栏内的 # 不应切出新块")
        guard case .markdown(let first) = doc.blocks[0].part else { return XCTFail() }
        XCTAssertTrue(first.hasPrefix("## 真标题"))
        XCTAssertTrue(first.contains("```bash"))
        XCTAssertTrue(first.contains("# 这是注释，不是三/一级标题"))
        XCTAssertTrue(first.contains("~~~"))
        guard case .markdown(let second) = doc.blocks[1].part else { return XCTFail() }
        XCTAssertTrue(second.hasPrefix("### 围栏后的标题"))
        XCTAssertFalse(first.contains("### 围栏后的标题"))
    }

    func testInvalidHeadingFormsAreIgnored() {
        let doc = NoteDocument(markdown: """
            #带标签不是标题
            ####### 七个井号不是标题
                # 四空格缩进是代码不是标题
            ##
            ## 正常标题 ##

            正文。
            """, directory: folder)

        XCTAssertEqual(doc.outline.map(\.title), ["正常标题"], "闭合 ## 应被去掉，其余非法形式忽略")
        XCTAssertEqual(doc.blocks.count, 2, "非法标题行留在序言块，不切新块")
        XCTAssertNil(doc.blocks[0].heading)
        XCTAssertEqual(doc.blocks[1].heading?.title, "正常标题")
    }

    func testDuplicateTitlesGetDistinctAnchors() {
        let doc = NoteDocument(markdown: """
            ## 总结
            第一段。

            内容一。

            ## 总结
            第二段。

            内容二。
            """, directory: folder)

        XCTAssertEqual(doc.outline.map(\.title), ["总结", "总结"])
        XCTAssertNotEqual(doc.outline[0].id, doc.outline[1].id, "同名章节必须各自拥有独立锚点")
        XCTAssertEqual(Set(doc.outline.map(\.id)).count, 2)
    }

    func testFormulaAndScreenshotBlocksKeepOutlineAnchorsValid() {
        let doc = NoteDocument(markdown: """
            ## 一、公式
            说明文字。

            $$E = mc^2$$

            公式后的续段。

            ### 1.1 图示
            ![原片截图 1](/local-img/1)
            图后说明。
            """, directory: folder)

        XCTAssertEqual(doc.outline.map(\.title), ["一、公式", "1.1 图示"])
        XCTAssertEqual(doc.blocks.map(\.id), Array(0..<doc.blocks.count), "块 id 必须连续")
        XCTAssertEqual(doc.outline.map(\.id), [0, 3])

        guard case .formula("E = mc^2") = doc.blocks[1].part else { return XCTFail("第二块应为公式") }
        XCTAssertNil(doc.blocks[1].heading)
        guard case .markdown(let continuation) = doc.blocks[2].part else { return XCTFail() }
        XCTAssertEqual(continuation, "公式后的续段。")
        XCTAssertNil(doc.blocks[2].heading)

        guard case .screenshot(let shot) = doc.blocks[4].part else { return XCTFail("第五块应为截图") }
        XCTAssertEqual(shot.id, 1)
        XCTAssertEqual(shot.label, "原片截图 1")
        XCTAssertEqual(doc.screenshots.map(\.id), [1])
        guard case .markdown(let tail) = doc.blocks[5].part else { return XCTFail() }
        XCTAssertEqual(tail, "图后说明。")
    }

    func testOutlineDepthsNormalizeRelativeToShallowestHeading() {
        let onlyH3 = NoteDocument(markdown: "### 甲\n\n#### 乙\n\n##### 丙\n\n###### 丁", directory: folder)
        XCTAssertEqual(onlyH3.outlineDepths, [0, 1, 2, 2], "没有更浅标题时以 H3 为顶层，最深只显示 2 级")

        let fromH2 = NoteDocument(markdown: "## 甲\n\n### 乙\n\n## 丙\n\n### 丁\n\n#### 戊", directory: folder)
        XCTAssertEqual(fromH2.outlineDepths, [0, 1, 0, 1, 2])

        let none = NoteDocument(markdown: "只有正文，没有标题。", directory: folder)
        XCTAssertTrue(none.outline.isEmpty)
        XCTAssertTrue(none.outlineDepths.isEmpty)
        XCTAssertEqual(none.blocks.count, 1)
        XCTAssertNil(none.blocks.first?.heading)
    }

    func testMixedHeadingSyntaxWithWindowsLineEndings() {
        let markdown = """
            > 来源链接：https://example.invalid/

            总标题
            ====

            ## **章节 A** [原片](https://example.invalid)
            正文

            二级标题
            ----

            > ## 引用里的标题
            - ## 列表里的标题

            ## 章节 B
            """
        let doc = NoteDocument(markdown: markdown.replacingOccurrences(of: "\n", with: "\r\n"), directory: folder)
        XCTAssertEqual(doc.outline.map(\.title), ["总标题", "章节 A 原片", "二级标题", "章节 B"])
        XCTAssertEqual(doc.outline.map(\.level), [1, 2, 2, 2])
        for item in doc.outline { XCTAssertEqual(doc.blocks[item.id].heading, item) }
    }

    func testLongerClosingFenceRestoresImagesAndPortableExport() async throws {
        let dir = folder.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir.appending(path: "images"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let bytes = Data([255, 216, 255, 217])
        try bytes.write(to: dir.appending(path: "images/3.jpg"))
        for mark in ["~", "`"] {
            let opening = String(repeating: mark, count: 4)
            let markdown = """
                \(opening)swift
                ## 不是标题
                \(opening.dropLast())
                ![代码示例](/local-img/2)
                \(opening)\(mark)

                ## 真标题
                ![截图](/local-img/3)
                """.replacingOccurrences(of: "\n", with: "\r\n")
            let doc = NoteDocument(markdown: markdown, directory: dir)
            XCTAssertEqual(doc.screenshots.map(\.id), [3])
            XCTAssertEqual(doc.outline.map(\.title), ["真标题"])
            let exported = try await NoteDocument.portable(markdown: markdown, directory: dir)
            XCTAssertEqual(exported, markdown.replacingOccurrences(of: "/local-img/3",
                with: "data:image/jpeg;base64,\(bytes.base64EncodedString())"))
        }
    }

    func testInlineParenFormulaDoesNotCrossLineIntoHeading() {
        let markdown = "## 标题 \\(a +\nb\\) 尾\n\n正文……\n"
        let doc = NoteDocument(markdown: markdown, directory: folder)
        // 跨行的 \(...\) 不是行内公式：标题只取 ATX 标题行，不含换行或下一行内容。
        XCTAssertEqual(doc.outline.map(\.title), ["标题 (a +"])
        XCTAssertFalse(doc.outline[0].title.contains("\n"))
        XCTAssertEqual(doc.blocks.first?.heading?.title, "标题 (a +")
        guard case .markdown(let first) = doc.blocks.first?.part else { return XCTFail("首块应为正文") }
        XCTAssertTrue(first.contains("## 标题 \\(a +"))
        XCTAssertFalse(first.contains("AURAINLINE"))
        // 下一行的 \\) 也不应被当作行内公式。
        guard case .markdown(let last) = doc.blocks.last?.part else { return XCTFail("末块应为正文") }
        XCTAssertTrue(last.contains("b\\) 尾"))
        XCTAssertTrue(doc.inlineFormulas.isEmpty)
    }

    func testBlockGapConstant() {
        XCTAssertEqual(NoteDocument.blockGap, 12)
    }
}

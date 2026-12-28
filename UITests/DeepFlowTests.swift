import XCTest

/// 深入流程测试（真机）：依赖真实登录态 / 已配置模型 / 已有历史笔记。
/// 前置不满足时 XCTSkip，不影响干净模拟器环境里的常规回归。
final class DeepFlowTests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AuraStaticUI"]
        app.launch()
        let later = app.buttons["稍后设置"]
        if later.waitForExistence(timeout: 6) { later.tap() }
        return app
    }

    /// 真实登录态：收藏夹应真实加载并可进入第一个收藏夹看视频列表
    @MainActor
    func testFavoritesLoggedIn() throws {
        let app = launch()
        XCTAssertTrue(app.tabButton("收藏").waitForExistence(timeout: 10), "主界面未出现")
        app.tapTab("收藏")
        if app.staticTexts["登录后查看收藏夹"].waitForExistence(timeout: 4) {
            throw XCTSkip("当前未登录哔哩哔哩，跳过真实收藏夹测试")
        }
        let count = app.staticTexts.containing(NSPredicate(format: "label ENDSWITH '个视频'")).firstMatch
        let error = app.staticTexts["收藏夹加载失败"]
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline, !count.exists, !error.exists { Thread.sleep(forTimeInterval: 0.5) }
        if error.exists { XCTFail("收藏夹加载失败") }
        XCTAssertTrue(count.exists, "收藏夹列表未加载出来")
        shot(app, "deep-01-favorites-folders")

        count.tap()
        let loaded = app.staticTexts.containing(NSPredicate(format: "label CONTAINS '已加载'")).firstMatch
        let end = Date().addingTimeInterval(15)
        while Date() < end, !loaded.exists { Thread.sleep(forTimeInterval: 0.5) }
        Thread.sleep(forTimeInterval: 1.5)
        shot(app, "deep-02-favorite-videos")
        XCTAssertTrue(app.buttons["select-all-videos"].waitForExistence(timeout: 4), "收藏视频页缺少「全选」")
        XCTAssertTrue(app.buttons["invert-videos"].exists, "收藏视频页缺少「反选」")
        XCTAssertTrue(app.navigationBars.buttons.element(boundBy: 0).exists, "收藏夹视频页应可返回")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["收藏夹"].waitForExistence(timeout: 5), "未能返回收藏夹列表")
    }

    /// 笔记页选择模式：日期分组行的「选择」入口 + 全选 / 反选 / 完成（不真正删除）
    @MainActor
    func testNoteSelectionSelectAllInvert() throws {
        let app = launch()
        XCTAssertTrue(app.tabButton("笔记").waitForExistence(timeout: 10), "主界面未出现")
        app.tapTab("笔记")
        if app.staticTexts["还没有记录"].waitForExistence(timeout: 4) {
            throw XCTSkip("没有历史笔记，跳过选择模式测试")
        }
        Thread.sleep(forTimeInterval: 1.0)
        let select = app.buttons["select-notes"].firstMatch
        XCTAssertTrue(select.waitForExistence(timeout: 6), "找不到日期分组行的「选择」入口")
        select.tap()
        let all = app.buttons["select-all-notes"].firstMatch
        let invert = app.buttons["invert-notes"].firstMatch
        let finish = app.buttons["finish-selection"].firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: 4), "编辑态缺少「全选」")
        XCTAssertTrue(invert.exists, "编辑态缺少「反选」")
        XCTAssertTrue(finish.exists, "编辑态缺少「完成」")
        let delete = app.buttons["delete-selected"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 4), "编辑态应保留删除按钮占位")
        XCTAssertFalse(delete.isEnabled, "未选中时删除按钮应禁用")
        all.tap()
        let enabled = NSPredicate(format: "isEnabled == true")
        expectation(for: enabled, evaluatedWith: delete)
        waitForExpectations(timeout: 4)
        let counter = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH '已选 '")).firstMatch
        XCTAssertTrue(counter.waitForExistence(timeout: 2), "全选后应显示已选计数")
        shot(app, "deep-40-select-all")
        invert.tap()
        let disabled = NSPredicate(format: "isEnabled == false")
        expectation(for: disabled, evaluatedWith: delete)
        waitForExpectations(timeout: 4)
        XCTAssertTrue(app.staticTexts["选择要删除的笔记"].waitForExistence(timeout: 3), "反选后应清空选择")
        shot(app, "deep-41-invert-cleared")
        finish.tap()
        XCTAssertTrue(select.waitForExistence(timeout: 4), "完成后应回到普通态")
    }

    /// 已有笔记：打开笔记 → 3 分段（笔记/原文/问答）+ 目录 → 一次真实大模型问答
    @MainActor
    func testHistoryNotePanelsAndChat() throws {
        let app = launch()
        XCTAssertTrue(app.tabButton("笔记").waitForExistence(timeout: 10), "主界面未出现")
        app.tapTab("笔记")
        if app.staticTexts["还没有记录"].waitForExistence(timeout: 4) {
            throw XCTSkip("没有历史笔记，跳过笔记面板与问答测试")
        }
        Thread.sleep(forTimeInterval: 1.0)
        shot(app, "deep-10-notes-list")

        // 打开最新一条笔记（点第一行）
        let title = app.staticTexts.containing(NSPredicate(format: "label CONTAINS ' · '")).firstMatch
        if title.waitForExistence(timeout: 6) {
            title.tap()
        } else if app.staticTexts.containing(NSPredicate(format: "label CONTAINS ' · '")).firstMatch.waitForExistence(timeout: 3) {
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS ' · '")).firstMatch.tap()
        } else {
            throw XCTSkip("没有可用于打开的历史笔记")
        }

        XCTAssertTrue(app.segmentButton("笔记").waitForExistence(timeout: 10), "笔记页的分段控件未出现")
        for name in ["笔记", "原文", "问答"] {
            XCTAssertTrue(app.segmentButton(name).exists, "缺少面板：\(name)")
        }
        XCTAssertFalse(app.segmentButton("大纲").exists, "大纲应已从分段移入「目录」")
        Thread.sleep(forTimeInterval: 1.0)
        shot(app, "deep-11-note")

        // 目录（原大纲）在工具栏 sheet
        let outline = app.buttons["目录"].firstMatch
        XCTAssertTrue(outline.waitForExistence(timeout: 4), "缺少目录按钮")
        outline.tap()
        XCTAssertTrue(app.navigationBars["目录"].waitForExistence(timeout: 5), "目录面板未打开")
        Thread.sleep(forTimeInterval: 0.6)
        shot(app, "deep-12-outline")
        app.buttons["完成"].firstMatch.tap()

        app.segmentButton("原文").tap(); Thread.sleep(forTimeInterval: 0.8); shot(app, "deep-13-transcript")
        app.segmentButton("问答").tap(); Thread.sleep(forTimeInterval: 0.8)

        // 真实问答：优先点建议问题按钮
        let suggestion = app.buttons.containing(NSPredicate(format: "label CONTAINS '核心观点'")).firstMatch
        let field = app.textFields["询问这篇笔记"]
        if suggestion.waitForExistence(timeout: 5) {
            shot(app, "deep-14-chat-empty")
            suggestion.tap()
        } else if field.waitForExistence(timeout: 3) {
            field.tap()
            field.typeText("这个视频讲什么？")
            app.buttons["发送"].firstMatch.tap()
        } else {
            XCTFail("问答界面未出现")
            return
        }
        Thread.sleep(forTimeInterval: 2.0)
        shot(app, "deep-15-chat-pending")

        // 等回复：进行中提示消失即视为返回（有错误文案则直接失败）
        let end = Date().addingTimeInterval(120)
        var done = false
        while Date() < end {
            let pending = app.staticTexts["正在查阅笔记和原文"].exists || app.buttons["停止回答"].exists
            if !pending {
                let err = app.staticTexts.containing(NSPredicate(format: "label CONTAINS '失败' OR label CONTAINS '无法连接' OR label CONTAINS '错误' OR label CONTAINS '超时'")).firstMatch
                if err.exists {
                    shot(app, "deep-16-chat-error")
                    XCTFail("问答失败：\(err.label)")
                }
                done = true
                break
            }
            Thread.sleep(forTimeInterval: 1.0)
        }
        XCTAssertTrue(done, "问答超时未返回")
        Thread.sleep(forTimeInterval: 1.0)
        shot(app, "deep-16-chat-answered")
    }

    /// 往视频输入框里写 BV 号：tap → typeText 后读回校验，最多重试 3 次（真机偶发首击失焦）
    @MainActor
    private func typeVideoID(_ id: String, into app: XCUIApplication) -> Bool {
        let field = app.descendants(matching: .any).matching(identifier: "video-input").firstMatch
        guard field.waitForExistence(timeout: 5) else { return false }
        for _ in 0..<3 {
            field.tap()
            Thread.sleep(forTimeInterval: 0.6)
            field.typeText(id)
            Thread.sleep(forTimeInterval: 0.8)
            if let value = field.value as? String, value.contains(id) { return true }
            Thread.sleep(forTimeInterval: 0.5)
        }
        return false
    }

    /// 无字幕短片 → 真机本地 SenseVoice 转写 → 大模型生成：完整跑通一条真实管线。
    @MainActor
    func testGenerateNoteWithoutSubtitleLocalASR() throws {
        try generateAndVerify(id: "BV1Px2jzWE3K", titleHint: "左眼", shots: "deep-2")
    }

    /// 无字幕但有口播的科普短视频 → 真机本地 SenseVoice 应转写出真实中文内容。
    @MainActor
    func testGenerateSpeechVideoLocalASR() throws {
        try generateAndVerify(id: "BV19i421h7Pe", titleHint: "器官", shots: "deep-3", expectSpeech: true)
    }

    /// 开始生成（入队即开始）→ 等完成 → 笔记首页打开笔记 → 原文面板。
    /// 若上次中断留下未完成任务，App 会先自动从断点续跑，这里会等它收尾再开始新任务。
    @MainActor
    private func generateAndVerify(id: String, titleHint: String, shots: String, expectSpeech: Bool = false) throws {
        let app = launch()
        XCTAssertTrue(app.tabButton("生成").waitForExistence(timeout: 10))
        app.tapTab("生成")

        // 未配置模型（干净模拟器）→ 跳过，不做真实生成
        if app.buttons["设置 AI 模型后即可开始生成"].waitForExistence(timeout: 2) {
            throw XCTSkip("尚未配置 AI 模型，跳过真实生成管线测试")
        }

        // 0) 上次中断遗留的任务会从断点续跑：先等队列清空（或出现失败态）
        if !app.staticTexts["队列为空"].waitForExistence(timeout: 4) {
            let resumeDeadline = Date().addingTimeInterval(180)
            while Date() < resumeDeadline {
                if app.staticTexts["队列为空"].exists || app.staticTexts["生成失败"].exists { break }
                Thread.sleep(forTimeInterval: 1.0)
            }
            shot(app, "\(shots)-19-after-resume")
        }

        // 1) 输入并开始生成（入队即开始）
        XCTAssertTrue(typeVideoID(id, into: app), "输入框未能写入 BV 号")
        let done = app.buttons["完成"].firstMatch
        if done.waitForExistence(timeout: 1.5) { done.tap() }
        if !app.buttons["开始生成"].waitForExistence(timeout: 2) { app.swipeUp() }
        guard app.buttons["开始生成"].waitForExistence(timeout: 3) else {
            XCTFail("找不到开始生成按钮")
            return
        }
        app.buttons["开始生成"].firstMatch.tap()
        // 队列卡标题优先取解析后的视频标题（info.title），解析很快时 BV 号可能一闪而过；两者任一出现即算入队
        let enqueued = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@ OR label CONTAINS[c] %@",
                                                           id, titleHint)).firstMatch
        XCTAssertTrue(enqueued.waitForExistence(timeout: 15), "任务未入队")
        shot(app, "\(shots)-20-enqueued")

        // 2) 入队即开始 → 等「暂停」出现，证明确实开跑了
        XCTAssertTrue(app.buttons["暂停"].firstMatch.waitForExistence(timeout: 20), "任务没有开始运行")

        // 3) 等完成：「暂停」消失（成功→卡片离开队列 / 失败→卡片里出现“生成失败”+重试）
        let end = Date().addingTimeInterval(300)
        var ticks = 0
        while Date() < end {
            if app.alerts.firstMatch.exists {
                let msg = app.alerts.firstMatch.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " / ")
                shot(app, "\(shots)-21-alert")
                XCTFail("弹窗中断：\(msg)")
                return
            }
            if app.staticTexts["生成失败"].exists {
                let labels = app.staticTexts.allElementsBoundByIndex.map(\.label).filter { !$0.isEmpty }
                shot(app, "\(shots)-21-failed")
                XCTFail("管线失败：\(labels.suffix(6))")
                return
            }
            if !app.buttons["暂停"].exists { break }
            if ticks == 12 { shot(app, "\(shots)-21-in-progress") }
            ticks += 1
            Thread.sleep(forTimeInterval: 1.0)
        }
        XCTAssertFalse(app.buttons["暂停"].exists, "管线超时未完成（300s）")
        shot(app, "\(shots)-22-queue-cleared")

        // 4) 笔记里应出现新笔记（只列 success；点击封面卡进入笔记详情）
        app.tapTab("笔记")
        let row = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", titleHint)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8), "笔记里没找到新笔记")
        shot(app, "\(shots)-23-history")
        row.tap()
        var opened = app.segmentButton("笔记").waitForExistence(timeout: 8)
        if !opened {
            Thread.sleep(forTimeInterval: 4)
            row.tap()
            opened = app.segmentButton("笔记").waitForExistence(timeout: 10)
        }
        XCTAssertTrue(opened, "笔记页未打开")
        Thread.sleep(forTimeInterval: 1.0)
        shot(app, "\(shots)-24-note")
        app.segmentButton("原文").tap()
        if expectSpeech {
            // 有口播：原文面板应出现真实转写片段（排除「共 N 条片段」这类固定文案）
            let segs = app.staticTexts.containing(NSPredicate(format: "label CONTAINS '条片段'")).firstMatch
            XCTAssertTrue(segs.waitForExistence(timeout: 5), "原文面板未显示转写片段")
            shot(app, "\(shots)-25-transcript")
            let labels = app.staticTexts.allElementsBoundByIndex.map(\.label)
                .filter { $0.count >= 6 && !$0.contains("条片段") && !$0.contains("视频笔记") }
            let chinese = labels.contains { label in
                label.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
            }
            XCTAssertTrue(chinese, "原文面板未见中文转写内容：\(labels.prefix(8))")
        } else {
            // 纯音乐/环境声：BGM 事件片段被过滤 → 转写为空 → 原文面板显示空态，笔记走纯画面兜底
            XCTAssertTrue(app.staticTexts["暂无转写内容"].waitForExistence(timeout: 5), "纯音乐视频的原文面板应为空态")
            shot(app, "\(shots)-25-transcript")
        }
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

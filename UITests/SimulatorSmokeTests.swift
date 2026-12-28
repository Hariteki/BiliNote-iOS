import XCTest

/// 模拟器冒烟：真实启动 App 走一遍主流程，逐步截图留档。
/// 首次引导 → 四 Tab → 开始生成一条视频（未配置模型 → 提示且任务保留）→ 删除任务 → 笔记/收藏/设置。
/// 对「已引导/未引导」两种状态都容错（跑第二次时引导页已被跳过）。
final class SimulatorSmokeTests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testWalkthrough() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AuraStaticUI"]
        app.launch()

        // 1. 首次引导
        let later = app.buttons["稍后设置"]
        if later.waitForExistence(timeout: 8) {
            shot(app, "01-onboarding")
            later.tap()
        }

        // 2. 四个 Tab（自绘悬浮胶囊）
        XCTAssertTrue(app.tabButton("笔记").waitForExistence(timeout: 10), "主界面 TabBar 未出现")
        for name in ["笔记", "生成", "收藏", "设置"] {
            XCTAssertTrue(app.tabButton(name).exists, "缺少 Tab：\(name)")
        }
        shot(app, "02-notes-home")

        app.tapTab("生成")
        // 非干净队列：若是上次冒烟误触发的固定测试视频（BV1GJ411x7h7），先删除自愈；其它任务则跳过
        if !app.staticTexts["队列为空"].waitForExistence(timeout: 5) {
            let testTask = app.staticTexts
                .containing(NSPredicate(format: "label CONTAINS[c] %@ OR label CONTAINS[c] %@",
                                        "Never Gonna Give You Up", "BV1GJ411x7h7")).firstMatch
            guard testTask.waitForExistence(timeout: 3) else {
                throw XCTSkip("设备处于非干净状态（已有非测试任务），跳过干净态冒烟；真实流程由 DeepFlowTests 覆盖")
            }
            for _ in 0..<3 {
                let del = app.buttons.matching(NSPredicate(format: "label == '删除'")).firstMatch
                guard del.waitForExistence(timeout: 3) else { break }
                del.tap()
                let confirm = app.alerts.firstMatch
                guard confirm.waitForExistence(timeout: 4) else { break }
                confirm.buttons["删除"].firstMatch.tap()
                if app.staticTexts["队列为空"].waitForExistence(timeout: 8) { break }
                Thread.sleep(forTimeInterval: 1)
            }
            guard app.staticTexts["队列为空"].waitForExistence(timeout: 6) else {
                throw XCTSkip("无法清理测试残留任务，跳过干净态冒烟")
            }
        }
        shot(app, "02-create-empty")

        // 3. 输入 BV 号：未配置模型（干净模拟器）→ 点「开始生成」弹提示且任务保留待开始；
        //    已配置模型（真机常见）→ 不点击开始生成（否则真的启动管线），仅验证输入卡就绪
        let field = app.descendants(matching: .any).matching(identifier: "video-input").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "找不到视频输入框")
        field.tap()
        field.typeText("BV1GJ411x7h7")
        let done = app.buttons["完成"].firstMatch
        if done.exists { done.tap() }
        let startButton = app.buttons["开始生成"].firstMatch
        if !startButton.waitForExistence(timeout: 2) { app.swipeUp() }
        XCTAssertTrue(startButton.waitForExistence(timeout: 3), "找不到开始生成按钮")

        let needsConfig = app.buttons["设置 AI 模型后即可开始生成"].exists
        if needsConfig {
            startButton.tap()
            XCTAssertTrue(app.staticTexts["BV1GJ411x7h7"].waitForExistence(timeout: 10), "队列里没出现新任务")

            let alert = app.alerts.firstMatch
            XCTAssertTrue(alert.waitForExistence(timeout: 6), "未配置模型点开始生成应弹提示")
            let message = alert.staticTexts
                .containing(NSPredicate(format: "label CONTAINS %@", "配置 AI 模型")).firstMatch
            XCTAssertTrue(message.exists, "提示文案不对：\(alert.staticTexts.allElementsBoundByIndex.map(\.label))")
            shot(app, "04-start-without-key")
            alert.buttons["好"].firstMatch.tap()

            // 4. 任务卡：封面占位 + 步骤链 + 开始/选项/删除
            shot(app, "03-queue-one")
            XCTAssertTrue(app.buttons["开始"].firstMatch.exists, "待开始任务应保留「开始」")

            // 5. 删除任务 → 回到空队列
            let delete = app.buttons.matching(NSPredicate(format: "label == '删除'")).firstMatch
            XCTAssertTrue(delete.waitForExistence(timeout: 5), "找不到任务删除按钮")
            delete.tap()
            let confirm = app.alerts.firstMatch
            XCTAssertTrue(confirm.waitForExistence(timeout: 5), "删除确认弹窗未出现")
            confirm.buttons["删除"].firstMatch.tap()
            XCTAssertTrue(app.staticTexts["队列为空"].waitForExistence(timeout: 6), "删除后队列应回到空态")
            shot(app, "05-queue-empty-again")
        } else {
            shot(app, "03-create-filled")
        }

        // 6. 笔记（空态或已有笔记：真机可能已有上次生成的笔记）
        app.tapTab("笔记")
        if app.staticTexts["还没有记录"].waitForExistence(timeout: 5) {
            shot(app, "06-notes-empty")
        } else {
            Thread.sleep(forTimeInterval: 2)
            shot(app, "06-notes-list")
        }

        // 7. 收藏：未登录看引导态 + 登录面板；已登录则只截图（真实收藏夹由 DeepFlowTests 覆盖）
        app.tapTab("收藏")
        if app.staticTexts["登录后查看收藏夹"].waitForExistence(timeout: 6) {
            shot(app, "07-favorites-guest")
            app.buttons["登录哔哩哔哩"].firstMatch.tap()
            let cancel = app.buttons["取消"].firstMatch
            XCTAssertTrue(cancel.waitForExistence(timeout: 8), "登录面板未出现")
            Thread.sleep(forTimeInterval: 3) // 等二维码（网络）或失败态稳定
            shot(app, "08-login-sheet")
            cancel.tap()
        } else {
            Thread.sleep(forTimeInterval: 2)
            shot(app, "07-favorites-logged-in")
        }

        // 8. 设置
        app.tapTab("设置")
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 5), "设置页未出现")
        shot(app, "09-settings")
    }

    /// 设置页各子页面截图（浅/深色两轮都跑）
    @MainActor
    func testSettingsSubpages() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AuraStaticUI"]
        app.launch()
        let later = app.buttons["稍后设置"]
        if later.waitForExistence(timeout: 5) { later.tap() }
        XCTAssertTrue(app.tabButton("设置").waitForExistence(timeout: 10))
        app.tapTab("设置")
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 5))

        let rows: [(row: String, title: String, shot: String)] = [
            ("AI 模型", "AI 模型", "10-settings-ai-model"),
            ("生成设置", "生成设置", "11-settings-generation"),
            ("音频转写", "音频转写", "12-settings-transcribe"),
            ("后台与通知", "后台与通知", "13-settings-background"),
            ("存储空间", "存储空间", "14-settings-storage"),
            ("关于 哔哩笔记", "关于 哔哩笔记", "15-settings-about"),
        ]
        for item in rows {
            let button = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", item.row)).firstMatch
            if !button.waitForExistence(timeout: 3) {
                app.swipeUp()
                XCTAssertTrue(button.waitForExistence(timeout: 3), "找不到设置项：\(item.row)")
            }
            button.tap()
            XCTAssertTrue(app.navigationBars[item.title].waitForExistence(timeout: 6), "\(item.title) 子页未打开")
            Thread.sleep(forTimeInterval: 1)
            shot(app, item.shot)
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 5), "未能返回设置页")
        }
    }

    @MainActor
    func testSearchKeyboardDismiss() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AuraStaticUI"]
        app.launch()
        let later = app.buttons["稍后设置"]
        if later.waitForExistence(timeout: 8) { later.tap() }
        XCTAssertTrue(app.tabButton("笔记").waitForExistence(timeout: 10), "主界面 TabBar 未出现")
        app.tapTab("笔记")

        let field = app.descendants(matching: .any).matching(identifier: "search-field").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 6), "找不到搜索输入框")
        XCTAssertFalse(app.buttons["dismiss-keyboard"].exists, "未聚焦时不应显示收起键盘按钮")
        field.tap()
        let dismiss = app.buttons["dismiss-keyboard"].firstMatch
        XCTAssertTrue(dismiss.waitForExistence(timeout: 5), "聚焦搜索框后应出现收起键盘按钮")
        shot(app, "20-search-focused")
        dismiss.tap()
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: dismiss)
        waitForExpectations(timeout: 4)
        shot(app, "21-search-dismissed")
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

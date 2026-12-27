import XCTest

/// 模拟器冒烟：真实启动 App 走一遍主流程，逐步截图留档。
/// 首次引导 → 四 Tab → 入队一条视频 → 未配置模型点「开始」的提示 → 删除任务 → 历史/收藏/设置。
/// 对「已引导/未引导」两种状态都容错（跑第二次时引导页已被跳过）。
final class SimulatorSmokeTests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testWalkthrough() throws {
        let app = XCUIApplication()
        app.launch()

        // 1. 首次引导
        let later = app.buttons["稍后设置"]
        if later.waitForExistence(timeout: 8) {
            shot(app, "01-onboarding")
            later.tap()
        }

        // 2. 四个 Tab + 空队列
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 10), "主界面 TabBar 未出现")
        for name in ["生成", "历史", "收藏", "设置"] {
            XCTAssertTrue(tabBar.buttons[name].exists, "缺少 Tab：\(name)")
        }
        guard app.staticTexts["队列为空"].waitForExistence(timeout: 5) else {
            throw XCTSkip("设备处于非干净状态（已有任务），跳过干净态冒烟；真实流程由 DeepFlowTests 覆盖")
        }
        shot(app, "02-create-empty")

        // 3. 入队一条视频
        let field = app.descendants(matching: .any).matching(identifier: "video-input").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "找不到视频输入框")
        field.tap()
        field.typeText("BV1GJ411x7h7")
        let done = app.buttons["完成"].firstMatch
        if done.exists { done.tap() }
        let addButton = app.buttons["加入识别队列"].firstMatch
        XCTAssertTrue(addButton.waitForExistence(timeout: 3))
        addButton.tap()
        XCTAssertTrue(app.staticTexts["BV1GJ411x7h7"].waitForExistence(timeout: 10), "队列里没出现新任务")
        shot(app, "03-queue-one")

        // 4. 未配置模型点「开始」→ 应弹提示且任务留在队列
        app.buttons["开始"].firstMatch.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 6), "未配置模型点开始应弹提示")
        let message = alert.staticTexts
            .containing(NSPredicate(format: "label CONTAINS %@", "配置 AI 模型")).firstMatch
        XCTAssertTrue(message.exists, "提示文案不对：\(alert.staticTexts.allElementsBoundByIndex.map(\.label))")
        shot(app, "04-start-without-key")
        alert.buttons["好"].firstMatch.tap()

        // 5. 删除任务 → 回到空队列
        let delete = app.buttons.matching(NSPredicate(format: "label == '删除'")).firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "找不到任务删除按钮")
        delete.tap()
        let confirm = app.alerts.firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "删除确认弹窗未出现")
        confirm.buttons["删除"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["队列为空"].waitForExistence(timeout: 6), "删除后队列应回到空态")
        shot(app, "05-queue-empty-again")

        // 6. 历史（空态）
        tabBar.buttons["历史"].tap()
        XCTAssertTrue(app.staticTexts["还没有记录"].waitForExistence(timeout: 5), "历史空态未出现")
        shot(app, "06-history-empty")

        // 7. 收藏：未登录看引导态 + 登录面板；已登录则只截图（真实收藏夹由 DeepFlowTests 覆盖）
        tabBar.buttons["收藏"].tap()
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
        tabBar.buttons["设置"].tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 5), "设置页未出现")
        shot(app, "09-settings")
    }

    /// 设置页各子页面截图（浅/深色两轮都跑）
    @MainActor
    func testSettingsSubpages() throws {
        let app = XCUIApplication()
        app.launch()
        let later = app.buttons["稍后设置"]
        if later.waitForExistence(timeout: 5) { later.tap() }
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 10))
        tabBar.buttons["设置"].tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 5))

        let rows: [(row: String, title: String, shot: String)] = [
            ("AI 模型", "AI 模型", "10-settings-ai-model"),
            ("生成设置", "生成设置", "11-settings-generation"),
            ("音频转写", "音频转写", "12-settings-transcribe"),
            ("后台与通知", "后台与通知", "13-settings-background"),
            ("存储空间", "存储空间", "14-settings-storage"),
            ("关于 BiliNote", "关于 BiliNote", "15-settings-about"),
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

    private func shot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

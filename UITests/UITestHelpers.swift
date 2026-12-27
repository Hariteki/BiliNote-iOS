import XCTest

extension XCUIApplication {
    /// 自绘悬浮 TabBar 的入口（系统 tabBars 已隐藏）；标识符 `tab-*`。
    func tapTab(_ title: String) {
        let identifiers: [String: String] = [
            "笔记": "tab-notes", "生成": "tab-create", "收藏": "tab-favorites", "设置": "tab-settings",
        ]
        let identifier = identifiers[title] ?? "tab-\(title)"
        let button = buttons[identifier]
        if !button.waitForExistence(timeout: 6) {
            button.tap()
            return
        }
        // 底栏被键盘/滚动遮挡时多点几次（真机偶发未命中）
        if button.isHittable {
            button.tap()
        } else {
            button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
    }

    func tabButton(_ title: String) -> XCUIElement {
        let identifiers: [String: String] = [
            "笔记": "tab-notes", "生成": "tab-create", "收藏": "tab-favorites", "设置": "tab-settings",
        ]
        return buttons[identifiers[title] ?? "tab-\(title)"]
    }

    /// 笔记详情分段：自绘分段暴露为按钮 `segment-<标题>`。
    func segmentButton(_ title: String) -> XCUIElement {
        buttons["segment-\(title)"]
    }
}

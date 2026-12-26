import XCTest

final class ComposerAnimationTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-skip-connect"]
        app.launch()
        return app
    }

    private func attachScreenshot(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func plusButton(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "composer.plus").firstMatch
    }

    private func inputField(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "composer.input").firstMatch
    }

    func testPlusExpandWithKeyboardVisible() throws {
        let app = launchApp()
        let input = inputField(in: app)
        XCTAssertTrue(input.waitForExistence(timeout: 15), "composer input should exist")
        input.tap()

        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 8), "software keyboard should be visible")
        sleep(1)

        let topButton = app.buttons["打开侧边栏"]
        XCTAssertTrue(topButton.waitForExistence(timeout: 5), "top bar should exist")
        let keyboardTopY = topButton.frame.midY
        XCTAssertGreaterThan(keyboardTopY, 75, "top bar must stay below the status bar with keyboard visible")

        let plus = plusButton(in: app)
        XCTAssertTrue(plus.waitForExistence(timeout: 5), "plus button should exist")
        plus.tap()
        usleep(300_000)
        attachScreenshot("keyboard-plus-expanded")
        sleep(1)
        XCTAssertEqual(plus.label, "收起功能面板")
        let expandedTopY = topButton.frame.midY
        XCTAssertLessThanOrEqual(
            abs(expandedTopY - keyboardTopY),
            1.5,
            "top bar must stay fixed when the + tray expands (before=\(keyboardTopY), after=\(expandedTopY))"
        )

        plus.tap()
        usleep(300_000)
        attachScreenshot("keyboard-plus-collapsed")
        sleep(1)
        XCTAssertEqual(plus.label, "展开附件与快捷功能")
    }

    func testPlusExpandWithoutKeyboard() throws {
        let app = launchApp()
        let plus = plusButton(in: app)
        XCTAssertTrue(plus.waitForExistence(timeout: 15), "plus button should exist")
        plus.tap()
        usleep(300_000)
        attachScreenshot("idle-plus-expanded")
        sleep(1)
        XCTAssertEqual(plus.label, "收起功能面板")
    }
    func testTopBarStaysFixedWhenKeyboardOpens() throws {
        let app = launchApp()
        let topButton = app.buttons["打开侧边栏"]
        XCTAssertTrue(topButton.waitForExistence(timeout: 15), "top bar should exist")
        sleep(1)
        let idleMidY = topButton.frame.midY
        XCTAssertGreaterThan(idleMidY, 75, "top bar must sit below the status bar")
        XCTAssertLessThan(idleMidY, 115, "top bar must not be double-inset")

        let input = inputField(in: app)
        XCTAssertTrue(input.waitForExistence(timeout: 5), "composer input should exist")
        input.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 8), "software keyboard should be visible")
        sleep(1)

        attachScreenshot("topbar-with-keyboard")
        let keyboardMidY = topButton.frame.midY
        XCTAssertLessThanOrEqual(
            abs(keyboardMidY - idleMidY),
            1.5,
            "top bar must stay fixed when keyboard opens (idle y=\(idleMidY), keyboard y=\(keyboardMidY))"
        )
    }

    func testSidebarSettingsKeepsSidebarContext() throws {
        let app = launchApp()
        let sidebarButton = app.buttons["打开侧边栏"]
        XCTAssertTrue(sidebarButton.waitForExistence(timeout: 15), "sidebar toggle should exist")
        sidebarButton.tap()

        let settingsButton = app.buttons["打开设置"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 5), "sidebar settings avatar should exist")
        attachScreenshot("sidebar-open")

        let screenWidth = app.frame.width
        XCTAssertLessThan(
            settingsButton.frame.maxX,
            screenWidth * 0.75,
            "sidebar dock should stay inside the narrowed sidebar"
        )

        settingsButton.tap()
        let closeButton = app.buttons["关闭"]
        XCTAssertTrue(closeButton.waitForExistence(timeout: 5), "settings sheet should open")
        attachScreenshot("settings-from-sidebar")
        closeButton.tap()
        sleep(1)

        XCTAssertTrue(
            settingsButton.waitForExistence(timeout: 5),
            "dismissing settings must return to the sidebar it was opened from"
        )
        attachScreenshot("sidebar-after-settings")
    }

}

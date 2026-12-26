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

        let plus = plusButton(in: app)
        XCTAssertTrue(plus.waitForExistence(timeout: 5), "plus button should exist")
        plus.tap()
        usleep(300_000)
        attachScreenshot("keyboard-plus-expanded")
        sleep(1)
        XCTAssertEqual(plus.label, "收起功能面板")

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
}

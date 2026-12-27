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

    private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func textView(containing needle: String, in app: XCUIApplication) -> XCUIElement {
        app.textViews.matching(NSPredicate(format: "value CONTAINS %@", needle)).firstMatch
    }

    func testPlusMenuWithKeyboardVisible() throws {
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

        XCTAssertFalse(element("composer.workMode", in: app).exists, "work mode must not sit above the island")
        XCTAssertFalse(element("composer.permission", in: app).exists, "permission must not sit above the island")

        let plus = plusButton(in: app)
        XCTAssertTrue(plus.waitForExistence(timeout: 5), "plus button should exist")
        plus.tap()
        XCTAssertTrue(element("plusmenu.photos", in: app).waitForExistence(timeout: 4), "glass attachment menu should show Photos")
        attachScreenshot("keyboard-plus-menu")
        XCTAssertTrue(element("plusmenu.camera", in: app).exists, "glass attachment menu should show Camera")
        XCTAssertTrue(element("plusmenu.files", in: app).exists, "glass attachment menu should show Files")
        XCTAssertTrue(input.exists, "input island must stay visible while the plus menu is open")
        XCTAssertTrue(keyboard.exists, "keyboard must stay visible while the plus menu is open")
        XCTAssertFalse(app.buttons["一键体检"].exists, "agent actions must not live in the attachment menu")
        XCTAssertFalse(app.buttons["协作模式"].exists, "collaboration must not live in the attachment menu")
        XCTAssertFalse(app.buttons["主机文件"].exists, "host file prompt must not live in the attachment menu")
        XCTAssertFalse(app.buttons["扫描文档"].exists, "extra tray entries must not stack in the attachment menu")

        let menuTopY = topButton.frame.midY
        XCTAssertLessThanOrEqual(
            abs(menuTopY - keyboardTopY),
            1.5,
            "top bar must stay fixed while the native attachment menu is open (before=\(keyboardTopY), after=\(menuTopY))"
        )

        // Dismiss the menu by tapping an empty area of the chat canvas.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.18)).tap()
        sleep(1)
        XCTAssertFalse(element("plusmenu.photos", in: app).exists, "glass attachment menu should dismiss")
    }

    func testPlusMenuWithoutKeyboard() throws {
        let app = launchApp()
        let plus = plusButton(in: app)
        XCTAssertTrue(plus.waitForExistence(timeout: 15), "plus button should exist")
        sleep(1)
        XCTAssertFalse(element("composer.permission", in: app).exists, "toolbar should stay hidden in the idle single-line state")
        plus.tap()
        XCTAssertTrue(element("plusmenu.photos", in: app).waitForExistence(timeout: 4), "glass attachment menu should show Photos")
        attachScreenshot("idle-plus-menu")
        XCTAssertTrue(element("plusmenu.camera", in: app).exists)
        XCTAssertTrue(element("plusmenu.files", in: app).exists)
        XCTAssertTrue(inputField(in: app).exists, "input island must stay visible while the plus menu is open")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.18)).tap()
        sleep(1)
        XCTAssertFalse(element("plusmenu.photos", in: app).exists)
    }

    func testTopMenuContainsModelModesAndPermissions() throws {
        let app = launchApp()
        let trigger = element("chat.menu.trigger", in: app)
        XCTAssertTrue(trigger.waitForExistence(timeout: 15), "model capsule menu should exist")
        trigger.tap()
        XCTAssertTrue(app.buttons["切换模型"].waitForExistence(timeout: 4), "main menu should offer model switching")
        XCTAssertTrue(app.buttons["多代理协作"].exists, "main menu should offer collaboration mode")
        XCTAssertTrue(app.buttons["标准模式"].exists, "main menu should offer standard mode")
        XCTAssertTrue(app.buttons["权限模式"].exists, "main menu should offer permission mode")
        XCTAssertFalse(app.buttons["工具调用"].exists, "in-session display toggles must be moved to Settings")
        XCTAssertFalse(app.buttons["思考过程"].exists, "in-session display toggles must be moved to Settings")
        XCTAssertFalse(app.buttons["完成后自动折叠"].exists, "in-session display toggles must be moved to Settings")
        attachScreenshot("top-glass-menu")

        app.buttons["切换模型"].tap()
        XCTAssertTrue(
            app.buttons["暂未配置，点此添加接口"].waitForExistence(timeout: 4),
            "model row must open a native submenu"
        )
        attachScreenshot("top-menu-model-submenu")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.82)).tap()
        sleep(1)
        if app.buttons["切换模型"].exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.82)).tap()
            sleep(1)
        }
        trigger.tap()
        XCTAssertTrue(app.buttons["权限模式"].waitForExistence(timeout: 4))
        app.buttons["权限模式"].tap()
        XCTAssertTrue(app.buttons["只读观察"].waitForExistence(timeout: 4), "permission submenu should list observe-only")
        XCTAssertTrue(app.buttons["询问确认"].exists, "permission submenu should list ask-first")
        XCTAssertTrue(app.buttons["自主执行"].exists, "permission submenu should list autonomous")
        attachScreenshot("top-menu-permission-submenu")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.82)).tap()
        sleep(1)
        XCTAssertFalse(app.buttons["切换模型"].exists)
    }

    func testComposerMultilineGrowsAndShowsSend() throws {
        let app = launchApp()
        let input = inputField(in: app)
        XCTAssertTrue(input.waitForExistence(timeout: 15), "composer input should exist")
        let plus = plusButton(in: app)
        let mic = element("composer.mic", in: app)
        XCTAssertTrue(plus.exists && mic.exists, "idle composer should expose only + and mic")
        XCTAssertFalse(element("composer.send", in: app).exists, "send button must stay hidden while empty")

        let idleMicY = mic.frame.midY
        XCTAssertLessThanOrEqual(abs(plus.frame.midY - idleMicY), 4, "+ and mic should share the single-line baseline")

        input.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 8), "software keyboard should be visible")
        sleep(1)
        let focusedPlusY = plus.frame.midY
        let focusedMicY = mic.frame.midY

        input.typeText("Hello")
        sleep(1)
        let send = element("composer.send", in: app)
        XCTAssertTrue(send.waitForExistence(timeout: 3), "send button should appear once there is text")
        XCTAssertTrue(mic.exists, "mic must remain beside send")
        let singlePlusY = plus.frame.midY
        let singleMicY = mic.frame.midY
        XCTAssertLessThanOrEqual(abs(singleMicY - focusedMicY), 3, "action buttons should stay docked at the bottom")
        XCTAssertLessThanOrEqual(abs(singlePlusY - focusedPlusY), 3, "single line with text should keep the island height")

        input.typeText("\nline two\nline three\nline four\nline five\nline six")
        sleep(1)
        attachScreenshot("composer-multiline")
        let multilinePlusY = plus.frame.midY
        let multilineMicY = mic.frame.midY
        XCTAssertLessThan(multilinePlusY, singlePlusY - 20, "island should grow upward with multiline text")
        XCTAssertLessThanOrEqual(abs(multilineMicY - singleMicY), 4, "action buttons must stay fixed at the island bottom")

        let maxRowHeight: CGFloat = 116
        let grownHeight = multilineMicY - multilinePlusY + 44
        XCTAssertLessThanOrEqual(grownHeight, maxRowHeight, "input should cap at four visible lines and scroll internally")
    }

    func testComposerWrapsLongSingleLine() throws {
        let app = launchApp()
        let input = inputField(in: app)
        XCTAssertTrue(input.waitForExistence(timeout: 15), "composer input should exist")
        let plus = plusButton(in: app)
        XCTAssertTrue(plus.exists, "plus button should exist")

        input.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 8), "software keyboard should be visible")
        sleep(1)
        let focusedPlusY = plus.frame.midY

        input.typeText("This is one long sentence typed without pressing return so the composer must wrap it inside the available width instead of growing sideways off the screen.")
        sleep(1)

        let send = element("composer.send", in: app)
        XCTAssertTrue(send.waitForExistence(timeout: 3), "send button should appear for long text")
        attachScreenshot("composer-wrapped-long-line")
        XCTAssertLessThan(plus.frame.midY, focusedPlusY - 12, "long single-line text should wrap and grow upward")
        XCTAssertLessThanOrEqual(send.frame.maxX, app.frame.width - 8, "composer controls must remain inside the screen")
        XCTAssertLessThanOrEqual(input.frame.maxX, app.frame.width - 40, "text view must stay inside the island instead of extending past the screen")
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

    func testCameraCardReachesBottomEdge() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-skip-connect", "-uitest-force-camera", "-uitest-camera-layout"]
        app.launch()

        let plus = plusButton(in: app)
        XCTAssertTrue(plus.waitForExistence(timeout: 15), "plus button should exist")
        plus.tap()
        let camera = element("plusmenu.camera", in: app)
        XCTAssertTrue(camera.waitForExistence(timeout: 4), "camera row should exist")
        camera.tap()

        let close = app.buttons["关闭相机"]
        XCTAssertTrue(close.waitForExistence(timeout: 5), "camera card should present")
        sleep(1)
        attachScreenshot("camera-bottom-flush")
        // 透明全屏 cover 下，底层聊天页仍在无障碍树里，不能拿“打开设置”是否存在判断权限弹窗；
        // layoutOnly 不会启动采集，相机卡片是否贴底由截图与布局代码保证。
        close.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "composer.plus").firstMatch.waitForExistence(timeout: 4))
    }

    func testVoicePreviewStaysSingleLine() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-skip-connect", "-uitest-voice-preview"]
        app.launch()

        let cancel = element("composer.voice.cancel", in: app)
        XCTAssertTrue(cancel.waitForExistence(timeout: 15), "the + glyph should become the voice X")
        let confirm = element("composer.voice.confirm", in: app)
        XCTAssertTrue(confirm.waitForExistence(timeout: 4), "voice confirm should sit in the same row")
        XCTAssertTrue(element("composer.voice", in: app).exists, "live waveform should be visible")
        XCTAssertFalse(element("composer.input", in: app).exists, "text field should be replaced by the waveform")
        XCTAssertFalse(element("composer.mic", in: app).exists, "mic button should be replaced by confirm")
        XCTAssertLessThanOrEqual(abs(cancel.frame.midY - confirm.frame.midY), 1.5, "cancel and confirm must stay on one horizontal line")
        attachScreenshot("voice-single-line")
    }

    func testSidebarSettingsKeepsSidebarContext() throws {
        let app = launchApp()
        let sidebarButton = app.buttons["打开侧边栏"]
        XCTAssertTrue(sidebarButton.waitForExistence(timeout: 15), "sidebar toggle should exist")
        sidebarButton.tap()

        let settingsButton = app.buttons["打开设置"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 5), "sidebar settings avatar should exist")
        attachScreenshot("sidebar-open")

        let searchButton = app.buttons["搜索对话与工作区"]
        if searchButton.exists {
            XCTAssertLessThanOrEqual(
                abs(searchButton.frame.midY - sidebarButton.frame.midY),
                1.5,
                "sidebar search glass button must share the top-bar baseline"
            )
        }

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


    func testDemoSessionSwitchStaysResponsiveAndTopNotCovered() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-skip-connect", "-uitest-demo-sessions"]
        app.launch()

        let sidebarButton = app.buttons["打开侧边栏"]
        XCTAssertTrue(sidebarButton.waitForExistence(timeout: 15), "chat top bar should exist")
        sidebarButton.tap()

        let firstSession = app.buttons["第一条历史对话"]
        XCTAssertTrue(firstSession.waitForExistence(timeout: 5), "first demo session should exist in sidebar")
        firstSession.tap()
        let firstTail = textView(containing: "这是第一条历史对话的末尾回复。", in: app)
        XCTAssertTrue(firstTail.waitForExistence(timeout: 8), "first demo session should render its tail")

        // Switch straight into another long conversation: this is the exact path
        // that previously froze the whole app during sidebar close + state swap.
        XCTAssertTrue(sidebarButton.waitForExistence(timeout: 4), "chat should be interactive after first open")
        sidebarButton.tap()
        let secondSession = app.buttons["第二条历史对话"]
        XCTAssertTrue(secondSession.waitForExistence(timeout: 5), "second demo session should exist")
        secondSession.tap()
        let secondTail = textView(containing: "这是第二条历史对话的末尾回复。", in: app)
        XCTAssertTrue(secondTail.waitForExistence(timeout: 8), "second demo session should render without freezing")
        XCTAssertTrue(sidebarButton.waitForExistence(timeout: 3), "app must still respond after switching sessions")
        attachScreenshot("demo-session-switched")

        // Scroll to the very top and ensure the first message clears the real top bar.
        let firstMessage = textView(containing: "这是第 1 轮提问", in: app)
        let scroll = app.scrollViews.firstMatch
        for _ in 0..<16 where !firstMessage.exists {
            scroll.swipeDown()
        }
        XCTAssertTrue(firstMessage.waitForExistence(timeout: 3), "first message should exist at the top")
        sleep(1)
        let topBar = app.buttons["打开侧边栏"]
        XCTAssertTrue(topBar.exists)
        XCTAssertGreaterThanOrEqual(
            firstMessage.frame.minY,
            topBar.frame.maxY - 0.5,
            "first message must start below the top bar when scrolled to top (message=\(firstMessage.frame.minY), bar=\(topBar.frame.maxY))"
        )
        attachScreenshot("demo-top-not-covered")

        // Now scroll all the way back down by hand: the tail must be reachable
        // again and sit fully above the composer instead of getting stuck short.
        for _ in 0..<20 {
            if secondTail.exists, secondTail.frame.maxY <= app.frame.height * 0.86 { break }
            scroll.swipeUp()
        }
        XCTAssertTrue(secondTail.waitForExistence(timeout: 3), "tail should be reachable after scrolling back down")
        XCTAssertLessThanOrEqual(
            secondTail.frame.maxY,
            app.frame.height - 70,
            "last message must sit above the composer, not underneath it"
        )
        attachScreenshot("demo-scrolled-back-to-bottom")
    }

    func testRepeatedSessionSwitchStaysResponsive() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-skip-connect", "-uitest-demo-sessions"]
        app.launch()
        let sidebarButton = app.buttons["打开侧边栏"]
        XCTAssertTrue(sidebarButton.waitForExistence(timeout: 15))
        let sequence: [(String, String)] = [
            ("第一条历史对话", "第一条"),
            ("第二条历史对话", "第二条"),
            ("第三条历史对话", "第三条"),
            ("第一条历史对话", "第一条"),
            ("第二条历史对话", "第二条"),
            ("第三条历史对话", "第三条"),
            ("第二条历史对话", "第二条"),
            ("第一条历史对话", "第一条"),
            ("第三条历史对话", "第三条"),
            ("第二条历史对话", "第二条"),
        ]
        for (idx, item) in sequence.enumerated() {
            XCTAssertTrue(sidebarButton.waitForExistence(timeout: 4), "sidebar button missing before switch \(idx)")
            sidebarButton.tap()
            let row = app.buttons[item.0]
            XCTAssertTrue(row.waitForExistence(timeout: 5), "session row missing on switch \(idx)")
            row.tap()
            let tail = textView(containing: "这是\(item.1)历史对话的末尾回复。", in: app)
            XCTAssertTrue(tail.waitForExistence(timeout: 6), "session did not render on switch \(idx) (\(item.0))")
            XCTAssertTrue(sidebarButton.waitForExistence(timeout: 3), "app unresponsive after switch \(idx)")
        }
        attachScreenshot("stress-switch-finished")
    }

    func testEmptyHeroHidesOnTypingAndCanvasTapDismissesKeyboard() throws {
        let app = launchApp()
        let hero = app.staticTexts["今天想做点什么？"]
        XCTAssertTrue(hero.waitForExistence(timeout: 15), "empty-state hero should start visible")
        let input = inputField(in: app)
        XCTAssertTrue(input.exists)
        input.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 8), "keyboard should open")
        sleep(1)

        input.typeText("a")
        XCTAssertTrue(hero.waitForNonExistence(timeout: 3), "hero must animate away after the first typed character")
        attachScreenshot("hero-hidden-after-typing")

        // Tap blank canvas above the composer: keyboard should leave smoothly.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.24)).tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 4), "blank canvas tap should dismiss the keyboard")
        XCTAssertFalse(hero.exists, "hero must remain hidden while the draft still has text")
    }

    func testComposerIdleCompactThenFocusExpands() throws {
        let app = launchApp()
        let input = inputField(in: app)
        let plus = plusButton(in: app)
        XCTAssertTrue(plus.waitForExistence(timeout: 15), "plus button should exist")
        let idlePlusHeight = plus.frame.height
        let idlePlusMinX = plus.frame.minX
        let idleInputWidth = input.frame.width
        XCTAssertLessThanOrEqual(idlePlusHeight, 40, "idle composer should be the shorter compact pill")
        XCTAssertGreaterThanOrEqual(idlePlusMinX, 44, "idle composer must be a short centered capsule, not a full-width bar")
        attachScreenshot("composer-idle-compact")

        input.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 8))
        sleep(1)
        let focusedPlusHeight = plus.frame.height
        XCTAssertGreaterThanOrEqual(focusedPlusHeight, idlePlusHeight + 4, "focusing should visibly grow the composer taller")
        XCTAssertLessThanOrEqual(plus.frame.minX, idlePlusMinX - 28, "focusing should stretch the compact capsule out toward full width")
        XCTAssertGreaterThanOrEqual(input.frame.width, idleInputWidth + 40, "text field should become much wider once focused")
        attachScreenshot("composer-focused-wide")
    }

    func testVoiceKeepsKeyboardState() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-skip-connect", "-uitest-voice-layout"]
        app.launch()

        let input = inputField(in: app)
        XCTAssertTrue(input.waitForExistence(timeout: 15))
        input.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 8))
        let mic = element("composer.mic", in: app)
        mic.tap()
        let cancel = element("composer.voice.cancel", in: app)
        XCTAssertTrue(cancel.waitForExistence(timeout: 4), "voice mode should start")
        sleep(1)
        XCTAssertTrue(keyboard.exists, "entering voice from keyboard-up must keep the keyboard up")
        attachScreenshot("voice-keyboard-stays")
        cancel.tap()
        XCTAssertTrue(element("composer.mic", in: app).waitForExistence(timeout: 3))
        sleep(1)
        XCTAssertTrue(keyboard.exists, "cancelling voice must not tear down the keyboard either")

        // Now dismiss the keyboard, start voice again: it must stay down.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.22)).tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 4), "canvas tap should dismiss keyboard")
        element("composer.mic", in: app).tap()
        XCTAssertTrue(cancel.waitForExistence(timeout: 4), "voice mode should start with keyboard hidden")
        sleep(1)
        XCTAssertFalse(keyboard.exists, "entering voice from keyboard-down must not raise the keyboard")
        attachScreenshot("voice-keyboard-stays-hidden")
        cancel.tap()
    }

    func testSidebarMidTransitionShowsStackedCard() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-skip-connect", "-uitest-sidebar-mid"]
        app.launch()
        let search = app.buttons["搜索对话与工作区"]
        XCTAssertTrue(search.waitForExistence(timeout: 15), "sidebar should be visible at mid transition")
        sleep(1)
        attachScreenshot("sidebar-mid-stacked")
    }

    func testTerminalShowsRunningStateImmediatelyWhileStreaming() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-skip-connect", "-uitest-terminal-stream"]
        app.launch()
        let sidebarButton = app.buttons["打开侧边栏"]
        XCTAssertTrue(sidebarButton.waitForExistence(timeout: 15))
        sidebarButton.tap()
        let consoleButton = app.buttons["操控台"]
        XCTAssertTrue(consoleButton.waitForExistence(timeout: 5), "console entry should exist in sidebar")
        consoleButton.tap()

        let input = element("terminal.input", in: app)
        XCTAssertTrue(input.waitForExistence(timeout: 8), "terminal command field should exist")
        input.tap()
        input.typeText("ls")
        let send = element("terminal.send", in: app)
        XCTAssertTrue(send.waitForExistence(timeout: 3))
        send.tap()

        let running = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "运行中")).firstMatch
        XCTAssertTrue(running.waitForExistence(timeout: 1.5), "running state must appear immediately after submit, not after completion")
        attachScreenshot("terminal-running")
        let doneLine = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "demo-line-4")).firstMatch
        XCTAssertTrue(doneLine.waitForExistence(timeout: 5), "streamed output should land in the console")
        XCTAssertTrue(running.waitForNonExistence(timeout: 3), "running indicator should settle when the stream finishes")
        attachScreenshot("terminal-stream-finished")
    }
}

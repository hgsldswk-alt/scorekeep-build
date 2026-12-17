import XCTest

final class FlowUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        executionTimeAllowance = 900
    }

    func testAAAWarmUpSimulator() {
        XCTExpectFailure("云端模拟器首次启动可能超时", strict: false)
        launch()
        app.terminate()
    }

    @discardableResult private func launch(_ arguments: [String] = [], language: String = "en", reset: Bool = true,
                                           skipWelcome: Bool = true) -> XCUIApplication {
        app = XCUIApplication()
        let locales = ["en": "en_US", "de": "de_DE", "nl": "nl_NL"]
        app.launchArguments = ["-ui-testing", "-AppleLanguages", "(\(language))",
                               "-AppleLocale", locales[language] ?? language.replacingOccurrences(of: "-", with: "_")]
        if reset { app.launchArguments.append("-reset") }
        if skipWelcome { app.launchArguments.append("-skip-first-paywall") }
        app.launchArguments += arguments
        app.launch()
        return app
    }

    @discardableResult private func tap(_ id: String, timeout: TimeInterval = 8, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let element = app.descendants(matching: .any).matching(identifier: id).firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "没找到 \(id)", file: file, line: line)
        for _ in 0..<3 where !element.isHittable { app.swipeUp() }
        element.tap()
        return element
    }

    private func label(_ id: String) -> String {
        let element = app.staticTexts.matching(identifier: id).firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 8), "没找到 \(id)")
        return element.label
    }

    func testStartRecordUndoSettleAndHistory() {
        launch()
        tap("table.new")
        tap("new.start")
        XCTAssertTrue(app.staticTexts["table.name"].waitForExistence(timeout: 8))

        tap("quick.winner.0")
        tap("quick.score.24")
        XCTAssertEqual(label("total.0"), "+24")
        XCTAssertEqual(label("total.3"), "-8")

        tap("round.record")
        tap("record.winner.1")
        tap("record.quick.48")
        tap("record.save")
        XCTAssertEqual(label("total.0"), "+40")

        tap("open.menu")
        tap("menu.undo")
        XCTAssertEqual(label("total.0"), "+24")

        tap("settle.open")
        XCTAssertTrue(app.staticTexts["settle.amount.0"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["share.image"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["share.link"].exists)
        tap("settle.close")
        XCTAssertTrue(app.staticTexts["milestone.record"].waitForExistence(timeout: 8),
                      "散场后未找到单局纪录卡\n\(app.debugDescription)")
        tap("sheet.close")
        XCTAssertTrue(app.buttons["table.new"].waitForExistence(timeout: 8))

        tap("open.history")
        XCTAssertTrue(app.buttons["history.row.0"].waitForExistence(timeout: 8))
    }

    func testEachModeAutofillsLastPlayer() {
        launch()
        tap("table.new")
        tap("new.start")
        tap("round.record")
        app.segmentedControls["record.mode"].buttons.element(boundBy: 1).tap()
        for (i, v) in ["30", "-10", "-5"].enumerated() {
            tap("record.entry.\(i)")
            app.typeText(v)
        }
        tap("record.save")
        XCTAssertEqual(label("total.0"), "+30")
        XCTAssertEqual(label("total.3"), "-15")
    }

    func testDataSurvivesRelaunch() {
        launch()
        tap("table.new")
        tap("new.start")
        tap("round.record")
        tap("record.winner.2")
        tap("record.quick.16")
        tap("record.save")
        app.terminate()
        launch(reset: false)
        XCTAssertEqual(label("total.0"), "+16")
    }

    func testIncomingCameraHandoffImportsThroughAppRoute() {
        let code = "q1YqU7Iy1FHKU7JSejpxxZNdU17u2v10Q9vTjQ1KOkrZQNHcxIys_Lx0IK9AySpa6eWM_c9m9AF5Tzf0P-_bBGIsWf50zy4gAyj1omuzUqyOUjJQpYGOoY6RjjGQVwTkRRsb6OgawnGsTrSpmY6RkY6uEZBvahELVJYLdEgtAA"
        launch(["-incoming-link", "scorekeep://j#" + code], skipWelcome: false)
        XCTAssertEqual(label("total.0"), "+86")
        XCTAssertFalse(app.buttons["paywall.buy"].exists)
    }

    func testTenthTableAndRoundRecordAppearTogetherAndOnlyOnce() {
        launch(["-pro", "-milestone-demo"])
        tap("settle.open")
        tap("settle.close")
        XCTAssertTrue(app.staticTexts["milestone.ten"].waitForExistence(timeout: 8),
                      "散场后未找到第十桌卡\n\(app.debugDescription)")
        XCTAssertTrue(app.staticTexts["milestone.record"].exists,
                      "第十桌卡出现时未找到单局纪录卡\n\(app.debugDescription)")
        XCTAssertTrue(app.buttons["milestone.ten.share"].exists)
        XCTAssertTrue(app.buttons["milestone.record.share"].exists)
        tap("sheet.close")
        XCTAssertTrue(app.buttons["table.new"].waitForExistence(timeout: 8))

        app.terminate()
        launch(["-pro"], reset: false)
        XCTAssertTrue(app.buttons["table.new"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["milestone.ten"].exists)
        XCTAssertFalse(app.staticTexts["milestone.record"].exists)
    }

    func testArchivedImageLinkAndPurchasedCSVOpenShareInTwoAppTaps() {
        for format in ["image", "link", "csv"] {
            launch(["-pro", "-demo"])
            tap("open.history")
            let button = "history.share.\(format).0"
            tap(button)
            assertActivityPanelOpened(after: button)
            app.terminate()
        }
    }

    func testPurchasedImageAndCSVOpenShareWithoutPreviewPrompt() {
        for format in ["image", "csv"] {
            launch(["-pro", "-demo"])
            tap("settle.open")
            let button = "share.\(format)"
            let target = app.descendants(matching: .any).matching(identifier: button).firstMatch
            let bar = app.buttons["settle.close"]
            XCTAssertTrue(target.waitForExistence(timeout: 8))
            for _ in 0..<5 where bar.exists && target.frame.maxY > bar.frame.minY - 4 { app.swipeUp() }
            tap(button)
            assertActivityPanelOpened(after: button)
            app.terminate()
        }
    }

    private func assertActivityPanelOpened(after button: String, file: StaticString = #filePath, line: UInt = #line) {
        let markers = NSPredicate(format: "identifier == %@ OR label IN %@",
                                  argumentArray: ["system.share", ["Copy", "Copy Photo", "Save Image", "Save to Files"]])
        let panel = app.descendants(matching: .any).matching(markers).firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 8), "\(button) 未打开系统分享面板\n\(app.debugDescription)", file: file, line: line)
        XCTAssertFalse(app.alerts.firstMatch.exists, "\(button) 出现意外弹窗\n\(app.debugDescription)", file: file, line: line)
        XCTAssertFalse(app.buttons["paywall.buy"].exists, "\(button) 出现意外付费页\n\(app.debugDescription)", file: file, line: line)
    }

    func testStoreScreenshots() {
        for language in ["en", "ja", "zh-Hans", "zh-Hant", "de", "nl"] {
            for (file, scene) in [("01-table", ""), ("02-record", "record"), ("03-settle", "settle"),
                                  ("04-history", "history"), ("05-new", "newTable")] {
                launch(["-demo"] + (scene.isEmpty ? [] : ["-scene", scene]), language: language)
                switch scene {
                case "": XCTAssertTrue(app.staticTexts["total.0"].waitForExistence(timeout: 8))
                case "record":
                    tap("record.winner.1")
                    tap("record.quick.24")
                    Thread.sleep(forTimeInterval: 1.2)
                case "settle": XCTAssertTrue(app.staticTexts["settle.amount.0"].waitForExistence(timeout: 8))
                case "history": XCTAssertTrue(app.buttons["history.row.0"].waitForExistence(timeout: 8))
                default: XCTAssertTrue(app.buttons["new.start"].waitForExistence(timeout: 8))
                }
                capture("store-\(language)-\(file)")
                app.terminate()
            }
        }
    }

    func testPaidScreenshot() {
        launch(["-scene", "paywall"], language: "zh-Hans")
        XCTAssertTrue(app.buttons["paywall.buy"].waitForExistence(timeout: 8))
        capture("paid-01-paywall")
    }

    func testWelcomeOffersFreePathOnlyOnce() {
        launch(skipWelcome: false)
        XCTAssertTrue(app.buttons["paywall.buy"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["paywall.restore"].exists)
        XCTAssertFalse(app.buttons["paywall.trial"].exists)
        XCTAssertTrue(app.buttons["sheet.close"].label.contains("Continue with Free"))
        tap("sheet.close")
        XCTAssertTrue(app.buttons["table.new"].waitForExistence(timeout: 8))
        app.terminate()
        launch(reset: false, skipWelcome: false)
        XCTAssertTrue(app.buttons["table.new"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["paywall.buy"].exists)
    }

    func testLegacyAndPurchasedUsersSkipWelcome() {
        for entitlement in ["-legacy", "-pro"] {
            launch([entitlement], skipWelcome: false)
            XCTAssertTrue(app.buttons["table.new"].waitForExistence(timeout: 8))
            XCTAssertFalse(app.buttons["paywall.buy"].exists)
            app.terminate()
        }
    }

    func testBuyingFromWelcomeUnlocksMorePlayers() {
        launch(skipWelcome: false)
        tap("paywall.buy")
        XCTAssertTrue(app.buttons["table.new"].waitForExistence(timeout: 8))
        tap("table.new")
        tap("players.plus")
        XCTAssertTrue(app.textFields["player.name.4"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["paywall.buy"].exists)
    }

    func testFreeCapsOpenPaywallWithoutPreview() {
        launch()
        tap("table.new")
        tap("players.plus")
        XCTAssertTrue(app.buttons["paywall.buy"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        tap("sheet.close")
        tap("new.start")
        for _ in 1..<5 {
            tap("table.new.active")
            tap("new.start")
        }
        tap("table.new.active")
        XCTAssertTrue(app.buttons["paywall.buy"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    func testThemePreviewPersistsAndCancelDoesNotUseIt() {
        launch(["-scene", "settings"])
        tap("theme.ocean")
        XCTAssertTrue(app.alerts.buttons["Cancel"].waitForExistence(timeout: 8))
        app.alerts.buttons["Cancel"].tap()
        tap("theme.ocean")
        XCTAssertTrue(app.alerts.buttons["Use once"].waitForExistence(timeout: 8))
        app.alerts.buttons["Use once"].tap()
        app.terminate()
        launch(["-scene", "settings"], reset: false)
        tap("theme.clay")
        XCTAssertTrue(app.buttons["paywall.buy"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    func testSettingsExposeFeedbackAndRestoreAndMenuOpensReminders() {
        launch()
        tap("open.menu")
        tap("menu.settings")
        XCTAssertTrue(app.buttons["settings.feedback"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["2522855586@qq.com"].exists)
        XCTAssertTrue(app.buttons["store.restore"].exists)
        tap("sheet.close")
        tap("open.menu")
        tap("menu.reminders")
        XCTAssertTrue(app.buttons["reminder.basic"].waitForExistence(timeout: 8))
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

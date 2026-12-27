import XCTest

final class KeyturnUITests: XCTestCase {
    private func launchApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launch()
        return app
    }

    func testMetroScanSheetAndAddOtp() {
        let app = launchApp()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'No verification codes yet'")).firstMatch.waitForExistence(timeout: 5))

        app.buttons["scan_qr_fab"].tap()
        XCTAssertTrue(app.buttons["tile_Scan QR Code"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["tile_Paste Code"].exists)
        XCTAssertTrue(app.buttons["tile_Enter Code Manually"].exists)
        XCTAssertTrue(app.buttons["tile_Discover on Network"].exists)

        app.buttons["tile_Paste Code"].tap()
        let field = app.textFields["paste_payload_field"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.tap()
        field.typeText("otpauth://totp/E2ETest:alice%40example.com?secret=JBSWY3DPEHPK3PXP&issuer=E2ETest")
        app.buttons["paste_add_button"].tap()

        XCTAssertTrue(app.staticTexts["E2ETest"].waitForExistence(timeout: 5))
    }

    func testApprovalsDenyLogsVerifiedEntry() {
        let app = launchApp()
        app.buttons["tab_approvals"].tap()
        XCTAssertTrue(app.staticTexts["No pending approvals"].waitForExistence(timeout: 5))

        app.buttons["Test 2FA Prompt"].tap()
        XCTAssertTrue(app.staticTexts["Approve secret access"].waitForExistence(timeout: 5))
        app.buttons["Deny"].tap()

        app.buttons["tab_activity"].tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Verified audit log'")).firstMatch.waitForExistence(timeout: 5))
    }

    func testMultiKeyUnlockCardRendersAndActivityRulesToggle() {
        let app = launchApp()
        app.buttons["tab_approvals"].tap()
        let simButton = app.buttons["Test 2-of-2 Unlock"]
        if simButton.waitForExistence(timeout: 5) {
            simButton.tap()
            XCTAssertTrue(app.staticTexts["Timed Lock · 1 of 2 keys"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["Turn Key"].exists)
        }

        app.buttons["tab_activity"].tap()
        app.buttons["Notification rules"].tap()
        XCTAssertTrue(app.staticTexts["Local alert rules"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["New agent created"].exists)
        XCTAssertTrue(app.staticTexts["Permissions updated"].exists)
        XCTAssertTrue(app.staticTexts["Timed lock completed"].exists)
    }

    func testCaptureAppStoreScreenshots() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["CAPTURE_SCREENSHOTS"] == "1",
            "Set TEST_RUNNER_CAPTURE_SCREENSHOTS=1 to capture App Store screenshots"
        )

        let outDir = "/tmp/keyturn-screenshots"
        try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

        func saveScreenshot(_ name: String) {
            let shot = XCUIScreen.main.screenshot()
            let url = URL(fileURLWithPath: "\(outDir)/\(name).png")
            try? shot.pngRepresentation.write(to: url)
            let attachment = XCTAttachment(screenshot: shot)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        func addAccountViaPaste(_ app: XCUIApplication, payload: String, expectedIssuer: String) {
            app.buttons["scan_qr_fab"].tap()
            XCTAssertTrue(app.buttons["tile_Paste Code"].waitForExistence(timeout: 3))
            app.buttons["tile_Paste Code"].tap()
            let field = app.textFields["paste_payload_field"]
            XCTAssertTrue(field.waitForExistence(timeout: 3))
            field.tap()
            field.typeText(payload)
            app.buttons["paste_add_button"].tap()
            XCTAssertTrue(app.staticTexts[expectedIssuer].waitForExistence(timeout: 5))
        }

        let app = launchApp()
        // Wait for startup prism beam animation to finish settling into left-leaning caustics.
        Thread.sleep(forTimeInterval: 2.0)

        addAccountViaPaste(
            app,
            payload: "keyturn://slot?secret=JBSWY3DPEHPK3PXP&epoch_key=demo-epoch-2026&slot=1&issuer=Rack%2001&label=prod-vault-gate",
            expectedIssuer: "Rack 01"
        )
        addAccountViaPaste(
            app,
            payload: "otpauth://totp/GitHub:aaron%40packablock.com?secret=NB2HI4DTHIXS633Q&issuer=GitHub",
            expectedIssuer: "GitHub"
        )
        addAccountViaPaste(
            app,
            payload: "otpauth://totp/Cloudflare:ops%40packablock.com?secret=MZXW6YTBOI======&issuer=Cloudflare",
            expectedIssuer: "Cloudflare"
        )

        // Wait for any "Code added" status toast banner to fade cleanly.
        Thread.sleep(forTimeInterval: 3.5)
        saveScreenshot("01-codes")

        // 02: Approvals 2FA card
        app.buttons["tab_approvals"].tap()
        XCTAssertTrue(app.buttons["Test 2FA Prompt"].waitForExistence(timeout: 5))
        app.buttons["Test 2FA Prompt"].tap()
        XCTAssertTrue(app.staticTexts["Approve secret access"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 3.5)
        saveScreenshot("02-approvals-2fa")

        // 03: Deny logs a verified audit entry, then show Timed Lock card
        app.buttons["Deny"].tap()
        XCTAssertTrue(app.buttons["Test 2-of-2 Unlock"].waitForExistence(timeout: 5))
        app.buttons["Test 2-of-2 Unlock"].tap()
        XCTAssertTrue(app.staticTexts["Timed Lock · 1 of 2 keys"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 3.5)
        saveScreenshot("03-timed-lock")

        // 04: Activity verified audit log (rules collapsed so blocks are prominent)
        app.buttons["tab_activity"].tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Verified audit log'")).firstMatch.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1.0)
        saveScreenshot("04-activity-audit-log")

        // 05: Windows Mobile Metro scan modal over Codes tab
        app.buttons["tab_codes"].tap()
        Thread.sleep(forTimeInterval: 0.5)
        app.buttons["scan_qr_fab"].tap()
        XCTAssertTrue(app.buttons["tile_Scan QR Code"].waitForExistence(timeout: 3))
        Thread.sleep(forTimeInterval: 0.5)
        saveScreenshot("05-metro-scan-modal")
    }
}

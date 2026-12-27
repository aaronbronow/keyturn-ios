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
}

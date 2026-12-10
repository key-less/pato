import XCTest

final class AccountAccessTests: XCTestCase {
    func testEmailCodeRetryAndChangeAddress() {
        let app = XCUIApplication()
        app.launchArguments.append("--pato-test-account-access")
        app.launch()

        let email = app.textFields["access-email"]
        let submit = app.buttons["access-submit"]
        XCTAssertTrue(email.waitForExistence(timeout: 15))
        XCTAssertFalse(submit.isEnabled)
        email.tap()
        email.typeText("pato@example.com")
        XCTAssertTrue(submit.isEnabled)
        submit.tap()

        let code = app.textFields["access-code"]
        XCTAssertTrue(code.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Revisa tu correo"].exists)
        XCTAssertFalse(submit.isEnabled)

        code.tap()
        code.typeText("12345678")
        XCTAssertTrue(submit.isEnabled)
        submit.tap()
        XCTAssertTrue(app.descendants(matching: .any)["access-error"].firstMatch.waitForExistence(timeout: 10))

        app.buttons["access-resend-code"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["access-resent"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(submit.isEnabled)

        app.buttons["access-change-email"].tap()
        XCTAssertTrue(email.waitForExistence(timeout: 10))
        XCTAssertEqual(email.value as? String, "pato@example.com")
        XCTAssertFalse(code.exists)
    }
}

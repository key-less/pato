import XCTest

final class ReminderTests: XCTestCase {
    func testPersonalReminderPersistsAndCanBeCompleted() {
        let app = XCUIApplication()
        app.launch()

        let name = app.textFields["Tu nombre"]
        XCTAssertTrue(name.waitForExistence(timeout: 15))
        name.tap()
        name.typeText("Pato de prueba")
        app.buttons["Entrar al estanque"].tap()

        openReminders(in: app)
        let title = app.textFields["¿Qué quieres recordar?"]
        title.tap()
        title.typeText("Preparar sorpresa")
        app.buttons["Guardar"].tap()

        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        if allow.waitForExistence(timeout: 5) {
            allow.tap()
        }
        XCTAssertTrue(app.staticTexts["Preparar sorpresa"].waitForExistence(timeout: 8))

        app.terminate()
        app.launch()
        openReminders(in: app)
        XCTAssertTrue(app.staticTexts["Preparar sorpresa"].exists)
        app.buttons["Completar"].tap()
        XCTAssertFalse(app.staticTexts["Preparar sorpresa"].exists)
    }

    private func openReminders(in app: XCUIApplication) {
        let reminders = app.descendants(matching: .any)["open-reminders"]
        XCTAssertTrue(reminders.waitForExistence(timeout: 10))
        if !reminders.isHittable { app.swipeUp() }
        reminders.tap()
        XCTAssertTrue(app.textFields["¿Qué quieres recordar?"].waitForExistence(timeout: 10))
    }
}

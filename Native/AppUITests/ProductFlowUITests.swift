import XCTest

final class ProductFlowUITests: XCTestCase {
    @MainActor
    func testEnglishMockNightAndDeviceRecovery() {
        let app = launch("-product-ui-en")
        capture(app, "01-welcome-en")
        press("start", in: app)
        capture(app, "02-connect-en")
        press("connectDevice", in: app)
        capture(app, "03-finding-en")
        waitFor("connectedContinue", in: app)
        capture(app, "04-connected-en")
        press("connectedContinue", in: app)
        capture(app, "05-bedtime-en")
        press("setBedtime", in: app)
        capture(app, "06-wake-en")
        press("setWake", in: app)
        waitFor("editBedtime", in: app)
        capture(app, "07-monitoring-en")

        control("Advance to bedtime", in: app)
        expect("Mock demo · Restricted", in: app)
        waitFor("snooze", in: app)
        capture(app, "08-reminder-en")
        press("snooze", in: app)
        expect("Mock demo · Temporarily unlocked", in: app)
        capture(app, "09-snoozed-en")
        control("Advance five minutes", in: app)
        expect("Mock demo · Restricted", in: app)
        expect("Ready now?", in: app)
        capture(app, "10-second-reminder-en")
        control("Wake with report", in: app)
        expect("Mock demo · Unrestricted", in: app)
        expect("Good morning", in: app)
        capture(app, "11-morning-report-en")
        let report = app.scrollViews["morningReport"]
        XCTAssertTrue(report.waitForExistence(timeout: 5))
        report.swipeUp()
        expect("Respiratory rate", in: app)
        XCTAssertTrue(app.buttons["closeReport"].isHittable)
        capture(app, "12-morning-scrolled-en")
        press("closeReport", in: app)

        control("Simulate disconnection", in: app)
        waitFor("reconnect", in: app)
        capture(app, "13-disconnected-en")
        press("reconnect", in: app)
        press("connectDevice", in: app)
        press("connectedContinue", in: app)
        waitFor("editBedtime", in: app)
        control("Wake without data", in: app)
        expect("No sleep data recorded", in: app)
        capture(app, "14-no-data-en")
    }

    @MainActor
    func testChineseOnboardingAndMorningReport() {
        let app = launch("-product-ui-zh")
        expect("开始", in: app, button: true)
        capture(app, "15-welcome-zh")
        press("start", in: app)
        expect("连接困困云", in: app)
        press("connectDevice", in: app)
        press("connectedContinue", in: app)
        expect("设定睡觉时间", in: app, button: true)
        capture(app, "16-bedtime-zh")
        press("setBedtime", in: app)
        press("setWake", in: app)
        waitFor("editBedtime", in: app)
        control("起床并显示晨报", in: app)
        expect("早上好", in: app)
        capture(app, "17-morning-report-zh")
    }

    @MainActor
    private func launch(_ language: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-product-ui-mock", "-product-ui-test", language]
        app.launch()
        waitFor("start", in: app)
        return app
    }

    @MainActor
    private func waitFor(_ name: String, in app: XCUIApplication,
                         file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.buttons[name].waitForExistence(timeout: 10), name, file: file, line: line)
    }

    @MainActor
    private func press(_ name: String, in app: XCUIApplication,
                       file: StaticString = #filePath, line: UInt = #line) {
        waitFor(name, in: app, file: file, line: line)
        app.buttons[name].tap()
    }

    @MainActor
    private func expect(_ label: String, in app: XCUIApplication, button: Bool = false,
                        file: StaticString = #filePath, line: UInt = #line) {
        let item = button ? app.buttons[label] : app.staticTexts[label]
        XCTAssertTrue(item.waitForExistence(timeout: 10), label, file: file, line: line)
    }

    @MainActor
    private func control(_ name: String, in app: XCUIApplication,
                         file: StaticString = #filePath, line: UInt = #line) {
        let controls = app.buttons["productControls"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            controls.exists && controls.isEnabled && controls.isHittable
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed, file: file, line: line)
        controls.tap()
        press(name, in: app, file: file, line: line)
    }

    @MainActor
    private func capture(_ app: XCUIApplication, _ name: String) {
        // Existence and hittability can precede the end of the 200 ms product dissolve.
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

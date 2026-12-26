#if DEBUG && os(iOS)
import UIKit
import XCTest

final class DuoReaderUITests: XCTestCase {
    @MainActor
    func testEpisode64AcceptsBothEdgesInPortrait() {
        let app = launchFixture()
        for (offset, x) in [CGFloat(0.05), 0.95].enumerated() {
            let row = openPicker(app)
            if offset == 0 { capture(app, "Duo-Chapters-Portrait") }
            selectEpisode64(in: app, row: row, x: x, call: offset + 1)
        }
    }

    #if DUO_HINGE_TESTS && targetEnvironment(simulator)
    @MainActor
    func testUnfoldedPortraitChapterEdgesAndSearch() throws {
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge)
        let original = hinge.angle
        defer { hinge.angle = original }
        hinge.angle = .pi
        let app = launchFixture()
        // Check the actual app viewport, not just the angle. The outer display is 466 pt wide.
        XCTAssertGreaterThan(app.frame.width, 550, "Expected open portrait: \(app.frame)")
        XCTAssertGreaterThan(app.frame.height, app.frame.width)
        print("Duo-Unfolded: \(app.frame) hinge=\(hinge.angle)")
        for (offset, x) in [CGFloat(0.05), 0.95].enumerated() {
            let row = openPicker(app)
            if offset == 0 { capture(app, "Duo-Unfolded-Portrait") }
            selectEpisode64(in: app, row: row, x: x, call: offset + 1)
        }
        let row = openPicker(app)
        let search = app.textFields["reader.chapterPicker.search"]
        search.tap()
        search.typeText("64\n")
        XCTAssertTrue(app.buttons["reader.chapterPicker.row.62"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 5))
        capture(app, "Duo-Unfolded-Search-64")
        selectEpisode64(in: app, row: row, x: 0.95, call: 3)
    }
    #endif

    @MainActor
    func testSearchAndLocateCurrentEpisode() {
        let app = launchFixture()
        let row = openPicker(app)
        let search = app.textFields["reader.chapterPicker.search"]
        search.tap()
        search.typeText("200\n")
        let last = app.buttons["reader.chapterPicker.row.199"]
        XCTAssertTrue(last.waitForExistence(timeout: 5))
        XCTAssertEqual(last.label, "第200集")
        XCTAssertFalse(row.exists)
        capture(app, "Duo-Search-200")

        app.buttons["reader.chapterPicker.current"].tap()
        XCTAssertTrue(app.buttons["reader.chapterPicker.clear"].waitForNonExistence(timeout: 5))
        assertCurrentEpisode(app)
        capture(app, "Duo-Locate-63")

        search.tap()
        search.typeText("64\n")
        XCTAssertTrue(app.buttons["reader.chapterPicker.row.62"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 5))
        capture(app, "Duo-Search-64")
        selectEpisode64(in: app, row: row, x: 0.95, call: 1)
    }

    @MainActor
    func testEpisode64WithAccessibilityText() {
        let app = launchFixture(largeText: true)
        let row = openPicker(app)
        XCTAssertGreaterThan(row.frame.height, 44)
        capture(app, "Duo-Chapters-LargeText")
        selectEpisode64(in: app, row: row, x: 0.95, call: 1)
    }

    @MainActor
    func testPlatformAccountsWithEmptyStore() {
        let app = launchFixture()
        app.buttons["duo.openPlatforms"].tap()
        XCTAssertTrue(app.navigationBars["平台账号"].waitForExistence(timeout: 5))
        for platform in ["PicACG", "JMComic"] {
            let match = NSPredicate(format: "label CONTAINS %@", platform)
            XCTAssertTrue(app.descendants(matching: .any).matching(match).firstMatch.waitForExistence(timeout: 5))
        }
        capture(app, "Duo-Settings-Platforms")
    }

    @MainActor
    func testNativeLoginAndRegistrationLayout() {
        let app = launchFixture()
        app.buttons["duo.login.picacg"].tap()
        XCTAssertTrue(app.navigationBars["PicACG"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.secureTextFields.firstMatch.waitForExistence(timeout: 5))
        assertRegistrationVisible(app, name: "Duo-Settings-PicACG")
    }

    @MainActor
    func testWebLoginAndRegistrationLayout() {
        let app = launchFixture()
        app.buttons["duo.login.nhentai"].tap()
        XCTAssertTrue(app.navigationBars["NHentai"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.secureTextFields.firstMatch.exists)
        assertRegistrationVisible(app, name: "Duo-Settings-Web")
    }

    @MainActor
    private func assertRegistrationVisible(_ app: XCUIApplication, name: String) {
        let register = app.descendants(matching: .any).matching(identifier: "platform.register").firstMatch
        if !register.isHittable { app.swipeUp() }
        XCTAssertTrue(register.wait(for: \.isHittable, toEqual: true, timeout: 5))
        capture(app, name)
    }

    @MainActor
    private func launchFixture(largeText: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let device = XCUIDevice.shared
        device.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-PicaXDuoUITests"]
        if largeText { app.launchArguments.append("-PicaXLargeText") }
        app.launch()
        let open = app.buttons["duo.openChapters"]
        XCTAssertTrue(open.waitForExistence(timeout: 15), "Expected the synthetic Debug fixture")
        // On the inner display the physical and interface orientations can differ.
        if app.frame.width > app.frame.height { device.orientation = .landscapeLeft }
        XCTAssertGreaterThan(app.frame.height, app.frame.width, "Expected a portrait window: \(app.frame)")
        let size = app.frame.size
        let widthClass = open.value as? String ?? "unknown"
        print("Duo-Viewport: \(size.width) x \(size.height) pt, horizontalSizeClass=\(widthClass)")
        return app
    }

    @MainActor
    private func openPicker(_ app: XCUIApplication) -> XCUIElement {
        app.buttons["duo.openChapters"].tap()
        assertCurrentEpisode(app)
        let row = app.buttons["reader.chapterPicker.row.63"]
        XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(row.label, "第64集")
        XCTAssertFalse(row.isSelected)
        // A text-sized button must not make both normalized coordinates pass.
        let field = app.textFields["reader.chapterPicker.search"]
        XCTAssertGreaterThan(row.frame.width, field.frame.width * 0.8)
        return row
    }

    @MainActor
    private func assertCurrentEpisode(_ app: XCUIApplication) {
        let current = app.buttons["reader.chapterPicker.row.62"]
        XCTAssertTrue(current.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(current.label, "第63集")
        XCTAssertTrue(current.isSelected)
    }

    @MainActor
    private func selectEpisode64(in app: XCUIApplication, row: XCUIElement, x: CGFloat, call: Int) {
        row.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5)).tap()
        let result = app.staticTexts["duo.selection"]
        XCTAssertTrue(result.waitForExistence(timeout: 5), "No callback at x=\(x)")
        XCTAssertEqual(result.label, "onSelect(63) #\(call)", "Wrong callback at x=\(x)")
    }

    @MainActor
    private func capture(_ app: XCUIApplication, _ name: String) {
        let screenshot = app.screenshot()
        let size = screenshot.image.size
        print("\(name): \(app.frame.size) pt, screenshot \(size.width * screenshot.image.scale) x \(size.height * screenshot.image.scale) px")
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
#endif

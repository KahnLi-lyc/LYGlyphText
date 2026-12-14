import XCTest

final class TextEffectsUITests: XCTestCase {
    @MainActor
    func testPreviewModesAndSampleSelections() {
        let app = XCUIApplication()
        app.launch()
        let menu = app.cells["openTextEffects"]
        for _ in 0 ..< 4 where !menu.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(menu.isHittable)
        menu.tap()
        let samples = app.segmentedControls["textEffectsSample"]
        let motion = app.segmentedControls["textEffectsMotion"]
        let palette = app.segmentedControls["textEffectsPalette"]
        XCTAssertTrue(samples.waitForExistence(timeout: 5))
        motion.buttons["流动"].tap()
        palette.buttons["暖色"].tap()
        samples.buttons["长文本"].tap()
        XCTAssertTrue(motion.buttons["静态"].isSelected)
        XCTAssertTrue(app.staticTexts.matching(identifier: "combinedPreview").firstMatch.label.contains("Midnight"))
        samples.buttons["短文本"].tap()
        XCTAssertTrue(motion.buttons["流动"].isSelected)
        XCTAssertTrue(palette.buttons["暖色"].isSelected)
        samples.buttons["Emoji"].tap()
        let emoji = app.staticTexts.matching(identifier: "gradientPreview").firstMatch
        XCTAssertTrue(emoji.waitForExistence(timeout: 5))
        XCTAssertTrue(emoji.label.contains("👨‍👩‍👧‍👦 👍🏽 🇸🇬 ❤️"))
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "Gradient-and-Emoji"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        app.tables["textEffectsPreviews"].swipeUp()
        XCTAssertTrue(app.navigationBars["渐变与跑马灯"].exists)
    }
}

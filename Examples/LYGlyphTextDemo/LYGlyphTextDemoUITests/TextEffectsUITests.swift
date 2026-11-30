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
        app.tables["textEffectsPreviews"].swipeUp()
        XCTAssertTrue(app.navigationBars["渐变与跑马灯"].exists)
    }
}

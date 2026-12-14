@testable import LYGlyphText
import UIKit
import XCTest

@MainActor
final class TextEffectLabelTests: XCTestCase {
    func testReduceMotionIsRespectedByDefaultOnAllLabels() {
        XCTAssertTrue(LYGlyphTextGradientLabel().respectsReduceMotion)
        XCTAssertTrue(LYGlyphTextMarqueeLabel().respectsReduceMotion)
        XCTAssertTrue(LYGlyphTextGradientMarqueeLabel().respectsReduceMotion)
        XCTAssertTrue(LabelEffects.allowsSystemMotion(respectsReduceMotion: false, systemReduceMotion: true))
        XCTAssertFalse(LabelEffects.allowsSystemMotion(respectsReduceMotion: true, systemReduceMotion: true))
        XCTAssertTrue(LabelEffects.allowsSystemMotion(respectsReduceMotion: true, systemReduceMotion: false))
    }

    func testRTLMarqueeUsesTheOppositeDirectionAndKeepsOneAccessibilityLabel() {
        let label = LYGlyphTextMarqueeLabel(frame: CGRect(x: 0, y: 0, width: 90, height: 36))
        let text = "أهلاً وسهلاً في استوديو النص المتحرك الطويل"
        label.text = text
        label.semanticContentAttribute = .forceRightToLeft
        label.effects.update(label: label, gradient: nil, marquee: .init(), allowsMotion: true)
        XCTAssertLessThan(label.effects.replicator.instanceTransform.m41, 0)
        XCTAssertEqual(label.accessibilityLabel, text)
        label.prepareForReuse()
        XCTAssertNil(label.effects.content.animation(forKey: "position.x"))
        XCTAssertEqual(label.effects.content.sublayers?.compactMap(\.contents).count, 0)
    }

    func testGradientStylesReuseRasterAndRemoveAnimation() {
        let label = LYGlyphTextGradientLabel(frame: CGRect(x: 0, y: 0, width: 160, height: 36))
        label.text = "文字 🌈"
        label.gradientStyle = .init(colors: [.systemRed, .systemBlue])
        label.layoutIfNeeded()
        XCTAssertEqual(label.effects.rasterBuildCount, 1)
        XCTAssertNotNil(label.effects.gradientLayer.mask?.contents)
        XCTAssertEqual(label.effects.content.sublayers?.compactMap(\.contents).count, 1)
        XCTAssertNil(label.effects.gradientLayer.animation(forKey: "colors"))
        label.gradientStyle = .init(colors: [.systemBlue, .systemGreen], motion: .flowing(duration: 2))
        label.layoutIfNeeded()
        XCTAssertEqual(label.effects.rasterBuildCount, 1)
        label.gradientStyle = .init(colors: [.systemBlue, .systemGreen])
        label.layoutIfNeeded()
        XCTAssertEqual(label.effects.rasterBuildCount, 1)
        XCTAssertNil(label.effects.gradientLayer.animation(forKey: "colors"))
        label.prepareForReuse()
        XCTAssertNil(label.text)
        XCTAssertNil(label.gradientStyle)
    }

    func testMarqueeUsesOneRasterForBothCopies() {
        let label = LYGlyphTextMarqueeLabel(frame: CGRect(x: 0, y: 0, width: 110, height: 36))
        label.text = "A long label to measure continuous scrolling"
        label.effects.update(label: label, gradient: nil, marquee: .init(), allowsMotion: true)
        XCTAssertEqual(label.effects.replicator.instanceCount, 2)
        XCTAssertEqual(label.effects.rasterBuildCount, 1)
        XCTAssertNotNil(label.effects.content.animation(forKey: "position.x"))
        label.effects.update(label: label, gradient: nil, marquee: .init(), allowsMotion: true)
        XCTAssertEqual(label.effects.rasterBuildCount, 1)
        label.text = "Short"
        label.effects.update(label: label, gradient: nil, marquee: .init(), allowsMotion: true)
        XCTAssertEqual(label.effects.replicator.instanceCount, 1)
        XCTAssertNil(label.effects.content.animation(forKey: "position.x"))
    }

    func testFontSizeAdjustmentFallsBackToUILabelDrawing() {
        let label = LYGlyphTextGradientLabel(frame: CGRect(x: 0, y: 0, width: 110, height: 36))
        label.text = "A long label"
        label.gradientStyle = .init(colors: [.systemRed, .systemBlue])
        label.adjustsFontSizeToFitWidth = true
        label.effects.update(label: label, gradient: label.gradientStyle, marquee: nil, allowsMotion: true)
        XCTAssertFalse(label.effects.isRendering)
    }

    func testCombinedMotionCanBeConfiguredIndependently() {
        let label = LYGlyphTextGradientMarqueeLabel(frame: CGRect(x: 0, y: 0, width: 110, height: 36))
        label.text = "A long label with two motion effects 👋"
        let flowing = LYGlyphTextGradientStyle(colors: [.systemRed, .systemBlue], motion: .flowing(duration: 2))
        label.effects.update(label: label, gradient: flowing, marquee: .init(), allowsMotion: true)
        XCTAssertNotNil(label.effects.content.animation(forKey: "position.x"))
        XCTAssertNotNil(label.effects.gradientLayer.animation(forKey: "colors"))
        label.effects.update(label: label, gradient: flowing, marquee: nil, allowsMotion: true)
        XCTAssertNil(label.effects.content.animation(forKey: "position.x"))
        XCTAssertNotNil(label.effects.gradientLayer.animation(forKey: "colors"))
        label.effects.update(label: label, gradient: flowing, marquee: .init(), allowsMotion: false)
        XCTAssertNil(label.effects.content.animation(forKey: "position.x"))
        XCTAssertNil(label.effects.gradientLayer.animation(forKey: "colors"))
    }
}

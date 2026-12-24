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
        label.effects.update(label: label, gradient: nil, marquee: .init(), motion: .running)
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
        XCTAssertNil(label.effects.gradientLayer.animation(forKey: GradientAnimation.key))
        label.gradientStyle = .init(colors: [.systemBlue, .systemGreen], motion: .flowing(duration: 2))
        label.layoutIfNeeded()
        XCTAssertEqual(label.effects.rasterBuildCount, 1)
        label.gradientStyle = .init(colors: [.systemBlue, .systemGreen])
        label.layoutIfNeeded()
        XCTAssertEqual(label.effects.rasterBuildCount, 1)
        XCTAssertNil(label.effects.gradientLayer.animation(forKey: GradientAnimation.key))
        label.prepareForReuse()
        XCTAssertNil(label.text)
        XCTAssertNil(label.gradientStyle)
    }

    func testMarqueeUsesOneRasterForBothCopies() {
        let label = LYGlyphTextMarqueeLabel(frame: CGRect(x: 0, y: 0, width: 110, height: 36))
        label.text = "A long label to measure continuous scrolling"
        label.effects.update(label: label, gradient: nil, marquee: .init(), motion: .running)
        XCTAssertEqual(label.effects.replicator.instanceCount, 2)
        XCTAssertEqual(label.effects.rasterBuildCount, 1)
        XCTAssertNotNil(label.effects.content.animation(forKey: "position.x"))
        label.effects.update(label: label, gradient: nil, marquee: .init(), motion: .running)
        XCTAssertEqual(label.effects.rasterBuildCount, 1)
        label.text = "Short"
        label.effects.update(label: label, gradient: nil, marquee: .init(), motion: .running)
        XCTAssertEqual(label.effects.replicator.instanceCount, 1)
        XCTAssertNil(label.effects.content.animation(forKey: "position.x"))
    }

    func testRepeatDelayDefaultsToContinuousScrollingAndRejectsInvalidValues() {
        XCTAssertEqual(LYGlyphTextMarqueeConfiguration().repeatDelay, 0)
        for delay in [TimeInterval.nan, .infinity, -.infinity, -1, 0] {
            XCTAssertEqual(LYGlyphTextMarqueeConfiguration(repeatDelay: delay), .init())
        }
    }

    func testRepeatDelayHoldsTheReadingOriginWithoutChangingTravelSpeed() throws {
        for direction in [UISemanticContentAttribute.forceLeftToRight, .forceRightToLeft] {
            let label = LYGlyphTextMarqueeLabel(frame: CGRect(x: 0, y: 0, width: 90, height: 36))
            label.semanticContentAttribute = direction
            label.text = "A long label to measure scrolling"
            label.marqueeConfiguration = .init(pointsPerSecond: 40, repeatSpacing: 20, repeatDelay: 1.5)
            let effects = label.effects
            effects.update(label: label, gradient: nil, marquee: label.marqueeConfiguration, motion: .running)
            let animation = try XCTUnwrap(effects.content.animation(forKey: "position.x") as? CAKeyframeAnimation)
            let origin = effects.content.position.x
            let distance = effects.content.bounds.width + 20
            let end = direction == .forceRightToLeft ? origin + distance : origin - distance
            XCTAssertEqual(animation.values as? [CGFloat], [origin, origin, end])
            XCTAssertEqual(animation.calculationMode, .linear)
            XCTAssertEqual(animation.repeatCount, .infinity)
            XCTAssertEqual(animation.duration, 1.5 + Double(distance) / 40, accuracy: 0.0001)
            let times = try XCTUnwrap(animation.keyTimes)
            XCTAssertEqual(times.count, 3)
            XCTAssertEqual(times.first, 0)
            XCTAssertEqual(times.last, 1)
            let hold = try XCTUnwrap(times.dropFirst().first)
            XCTAssertEqual(hold.doubleValue * animation.duration, 1.5, accuracy: 0.0001)
            label.prepareForReuse()
            XCTAssertNil(effects.content.animation(forKey: "position.x"))
            XCTAssertEqual(label.marqueeConfiguration?.repeatDelay, 0)
        }
    }

    func testChangingRepeatDelayOnlyReplacesScrollAndStableLayoutsKeepItsProgress() throws {
        let label = LYGlyphTextGradientMarqueeLabel(frame: CGRect(x: 0, y: 0, width: 100, height: 36))
        label.text = "A long title with flowing colors"
        let style = LYGlyphTextGradientStyle(colors: [.red, .blue], motion: .flowing(duration: 2))
        let effects = label.effects
        func update(_ motion: LabelEffects.MotionState = .running) {
            effects.update(label: label, gradient: style, marquee: label.marqueeConfiguration, motion: motion)
        }
        update()
        let gradient = try XCTUnwrap(effects.gradientLayer.animation(forKey: GradientAnimation.key))
        let continuous = try XCTUnwrap(effects.content.animation(forKey: "position.x") as? CABasicAnimation)
        let installations = effects.animationInstallCount
        label.marqueeConfiguration = .init(repeatDelay: 2)
        update()
        let delayed = try XCTUnwrap(effects.content.animation(forKey: "position.x") as? CAKeyframeAnimation)
        XCTAssertEqual(delayed.duration, continuous.duration + 2, accuracy: 0.0001)
        update()
        label.pauseMotion()
        update(.paused)
        XCTAssertEqual(effects.content.speed, 0)
        label.resumeMotion()
        update()
        XCTAssertEqual(effects.content.speed, 1)
        XCTAssertEqual(effects.content.animation(forKey: "position.x")?.beginTime, delayed.beginTime)
        XCTAssertEqual(effects.animationInstallCount, installations + 1)
        label.marqueeConfiguration = .init()
        update()
        XCTAssertTrue(effects.content.animation(forKey: "position.x") is CABasicAnimation)
        XCTAssertEqual(effects.gradientLayer.animation(forKey: GradientAnimation.key)?.beginTime, gradient.beginTime)
        XCTAssertEqual(effects.animationInstallCount, installations + 2)
        XCTAssertEqual(effects.rasterBuildCount, 1)
    }

    func testFontSizeAdjustmentFallsBackToUILabelDrawing() {
        let label = LYGlyphTextGradientLabel(frame: CGRect(x: 0, y: 0, width: 110, height: 36))
        label.text = "A long label"
        label.gradientStyle = .init(colors: [.systemRed, .systemBlue])
        label.adjustsFontSizeToFitWidth = true
        label.effects.update(label: label, gradient: label.gradientStyle, marquee: nil, motion: .running)
        XCTAssertFalse(label.effects.isRendering)
    }

    func testVerticalModesInvalidateRasterAndMoveTheActualGlyphs() throws {
        let label = LYGlyphTextGradientLabel(frame: CGRect(x: 0, y: 0, width: 180, height: 120))
        label.font = .systemFont(ofSize: 28)
        label.text = "Top"
        label.gradientStyle = .init(colors: [.red, .blue])

        var minimumRows: [Int] = []
        for mode in [UIView.ContentMode.top, .left, .bottom] {
            label.contentMode = mode
            label.layoutIfNeeded()
            let contents = try XCTUnwrap(label.effects.gradientLayer.mask?.contents)
            guard CFGetTypeID(contents as CFTypeRef) == CGImage.typeID else {
                XCTFail("Expected a Core Graphics image in the mask layer")
                return
            }
            // swiftformat:disable:next noForceUnwrapInTests
            let mask = contents as! CGImage
            try minimumRows.append(XCTUnwrap(nontransparentRows(in: mask).first))
        }
        XCTAssertLessThan(minimumRows[0], minimumRows[1])
        XCTAssertLessThan(minimumRows[1], minimumRows[2])
        XCTAssertEqual(label.effects.rasterBuildCount, 3)
        XCTAssertEqual(label.effects.inputBuildCount, 1)
    }

    func testSizingAndTighteningReturnToUIKitAndRestoreTheEffect() {
        let label = LYGlyphTextGradientLabel(frame: CGRect(x: 0, y: 0, width: 80, height: 36))
        label.lineBreakMode = .byTruncatingTail
        label.text = "A long display title"
        label.gradientStyle = .init(colors: [.red, .blue])
        label.layoutIfNeeded()
        XCTAssertTrue(label.effects.isRendering)

        label.allowsDefaultTighteningForTruncation = true
        label.layoutIfNeeded()
        XCTAssertFalse(label.effects.isRendering)
        label.text = "Fit"
        label.layoutIfNeeded()
        XCTAssertTrue(label.effects.isRendering)

        label.minimumScaleFactor = 0.6
        label.baselineAdjustment = .alignCenters
        label.layoutIfNeeded()
        XCTAssertFalse(label.effects.isRendering)
        label.minimumScaleFactor = 0
        label.layoutIfNeeded()
        XCTAssertTrue(label.effects.isRendering)
    }

    func testRTLResizeChangesTheAnimationOriginWithoutRebuildingText() throws {
        let label = LYGlyphTextMarqueeLabel(frame: CGRect(x: 0, y: 0, width: 95, height: 36))
        label.semanticContentAttribute = .forceRightToLeft
        label.text = "عنوان طويل لشريط متحرك"
        func update() throws -> CABasicAnimation {
            label.effects.update(label: label, gradient: nil, marquee: label.marqueeConfiguration, motion: .running)
            return try XCTUnwrap(label.effects.content.animation(forKey: "position.x") as? CABasicAnimation)
        }
        let before = try update()
        label.bounds.size.width += 20
        let after = try update()
        let from = try XCTUnwrap(after.fromValue as? CGFloat)
        let to = try XCTUnwrap(after.toValue as? CGFloat)
        XCTAssertEqual(from - (before.fromValue as? CGFloat ?? .infinity), 20, accuracy: 0.001)
        XCTAssertGreaterThan(to, from)
        XCTAssertEqual(label.effects.rasterBuildCount, 1)
        XCTAssertEqual(label.effects.inputBuildCount, 1)
    }

    func testLongTextUpdatesOnlyOnInvalidationAndEmptyPaletteUsesUILabel() {
        let label = LYGlyphTextGradientLabel(frame: CGRect(x: 0, y: 0, width: 260, height: 36))
        label.text = String(repeating: "A long title ", count: 100)
        label.gradientStyle = .init(colors: [.red, .blue])
        for _ in 0 ..< 5 {
            label.setNeedsLayout()
            label.layoutIfNeeded()
        }
        XCTAssertEqual(label.effects.inputBuildCount, 1)
        XCTAssertEqual(label.effects.rasterBuildCount, 1)
        label.text = "Different title"
        label.layoutIfNeeded()
        XCTAssertEqual(label.effects.inputBuildCount, 2)
        XCTAssertEqual(label.effects.rasterBuildCount, 2)
        label.gradientStyle = .init(colors: [], locations: [], motion: .flowing(duration: 2))
        label.layoutIfNeeded()
        XCTAssertFalse(label.effects.isRendering)
        XCTAssertNil(label.gradientStyle?.locations)
        XCTAssertEqual(label.gradientStyle?.motion, .static)
    }

    func testStableLayoutReusesMetricsPaletteGeometryAndAnimations() throws {
        let label = LYGlyphTextGradientMarqueeLabel(frame: CGRect(x: 0, y: 0, width: 100, height: 36))
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        host.addSubview(label)
        label.text = "A long title that scrolls past the viewport"
        let dynamic = UIColor { $0.userInterfaceStyle == .dark ? .white : .black }
        var style = LYGlyphTextGradientStyle(colors: [dynamic, .systemRed], motion: .flowing(duration: 2))
        func update(_ motion: LabelEffects.MotionState = .running) {
            label.effects.update(label: label, gradient: style, marquee: label.marqueeConfiguration, motion: motion)
        }
        let effects = label.effects
        update()
        let layers = effects.layerUpdateCount
        let animationCount = effects.animationInstallCount
        let rasterCount = effects.rasterBuildCount
        let inputCount = effects.inputBuildCount
        for _ in 0 ..< 12 {
            update()
        }
        XCTAssertEqual(effects.widthMeasurementCount, 1)
        XCTAssertEqual(effects.paletteResolutionCount, 1)
        XCTAssertEqual(effects.layerUpdateCount, layers)
        XCTAssertEqual(effects.animationInstallCount, animationCount)

        let originalStart = try XCTUnwrap(effects.content.animation(forKey: "position.x")).beginTime
        label.bounds.size.width += 12
        update()
        update(.paused)
        update()
        XCTAssertEqual(effects.content.animation(forKey: "position.x")?.beginTime, originalStart)
        XCTAssertEqual(effects.widthMeasurementCount, 1)
        XCTAssertGreaterThan(effects.layerUpdateCount, layers)

        style = .init(colors: [dynamic, .systemRed], endPoint: CGPoint(x: 0.5, y: 1))
        update()
        XCTAssertEqual(effects.rasterBuildCount, rasterCount)
        XCTAssertEqual(effects.inputBuildCount, inputCount)
        XCTAssertEqual(effects.paletteResolutionCount, 1)

        label.invalidateIntrinsicContentSize()
        update()
        XCTAssertEqual(effects.widthMeasurementCount, 2)
        if #available(iOS 17, *) {
            label.traitOverrides.userInterfaceStyle = .dark
            label.traitOverrides.preferredContentSizeCategory = .accessibilityExtraLarge
            label.updateTraitsIfNeeded()
            XCTAssertEqual(label.traitCollection.preferredContentSizeCategory, .accessibilityExtraLarge)
            update()
            XCTAssertEqual(effects.paletteResolutionCount, 2)
            XCTAssertEqual(effects.widthMeasurementCount, 3)
            XCTAssertEqual((effects.gradientLayer.colors as? [CGColor])?.first, UIColor.white.cgColor)
        }
    }

    func testPauseAndResumeKeepBothCoreAnimationTimelines() throws {
        let label = LYGlyphTextGradientMarqueeLabel(frame: CGRect(x: 0, y: 0, width: 100, height: 36))
        label.text = "A title long enough to scroll"
        let style = LYGlyphTextGradientStyle(colors: [.red, .blue], motion: .flowing(duration: 2))
        func update(_ motion: LabelEffects.MotionState) {
            label.effects.update(label: label, gradient: style, marquee: label.marqueeConfiguration, motion: motion)
        }
        update(.running)
        let moving = try XCTUnwrap(label.effects.content.animation(forKey: "position.x"))
        let flowing = try XCTUnwrap(label.effects.gradientLayer.animation(forKey: GradientAnimation.key))
        label.pauseMotion()
        let frozen = label.effects.content.timeOffset
        XCTAssertGreaterThan(frozen, 0)
        update(.paused)
        XCTAssertEqual(label.effects.content.speed, 0)
        XCTAssertEqual(label.effects.content.timeOffset, frozen)
        label.resumeMotion()
        update(.running)
        XCTAssertEqual(label.effects.content.speed, 1)
        XCTAssertEqual(label.effects.content.timeOffset, 0)
        XCTAssertEqual(label.effects.content.convertTime(CACurrentMediaTime(), from: nil), frozen, accuracy: 0.1)
        XCTAssertEqual(label.effects.content.animation(forKey: "position.x")?.beginTime, moving.beginTime)
        XCTAssertEqual(
            label.effects.gradientLayer.animation(forKey: GradientAnimation.key)?.beginTime,
            flowing.beginTime
        )

        update(.disabled)
        XCTAssertNil(label.effects.content.animation(forKey: "position.x"))
        XCTAssertNil(label.effects.gradientLayer.animation(forKey: GradientAnimation.key))
        XCTAssertEqual(label.effects.replicator.instanceCount, 1)
        XCTAssertNotNil(label.effects.gradientLayer.mask?.contents)
        XCTAssertEqual(label.effects.gradientLayer.colors?.count, 2)
    }

    func testGradientTranslatesAcrossOneMatchingPalettePeriod() throws {
        let label = LYGlyphTextGradientLabel(frame: CGRect(x: 0, y: 0, width: 130, height: 36))
        label.text = "Gradient"
        let style = LYGlyphTextGradientStyle(
            colors: [.red, .green, .blue],
            locations: [0.1, 0.3, 0.8],
            motion: .flowing(duration: 2)
        )
        label.effects.update(label: label, gradient: style, marquee: nil, motion: .running)
        let layer = label.effects.gradientLayer
        let group = try XCTUnwrap(layer.animation(forKey: GradientAnimation.key) as? CAAnimationGroup)
        let start = try XCTUnwrap(group.animations?.first as? CAKeyframeAnimation)
        XCTAssertEqual(start.keyTimes, [0, 1])
        XCTAssertEqual(start.calculationMode, .linear)
        XCTAssertEqual((start.values as? [NSValue])?.map(\.cgPointValue.x), [-2, 0])
        let colors = try XCTUnwrap(layer.colors as? [CGColor])
        let locations = try XCTUnwrap(layer.locations?.map(\.doubleValue))
        for (index, position) in locations.enumerated() where position > 2.0 / 3 {
            let repeated = try XCTUnwrap(locations.firstIndex { abs($0 - (position - 2.0 / 3)) < 0.0001 })
            XCTAssertEqual(colors[index], colors[repeated])
        }
    }

    func testInsetGradientAxisCoversBothEdgesAtTheStartAndEndOfItsCycle() throws {
        let label = LYGlyphTextGradientLabel(frame: CGRect(x: 0, y: 0, width: 240, height: 36))
        label.text = "Wide title with an inset gradient"
        let style = LYGlyphTextGradientStyle(
            colors: [.red, .blue], startPoint: CGPoint(x: 0.25, y: 0.5), endPoint: CGPoint(x: 0.75, y: 0.5),
            motion: .flowing(duration: 2)
        )
        label.effects.update(label: label, gradient: style, marquee: nil, motion: .running)
        let layer = label.effects.gradientLayer
        let group = try XCTUnwrap(layer.animation(forKey: GradientAnimation.key) as? CAAnimationGroup)
        let endpoints = try XCTUnwrap(group.animations as? [CAKeyframeAnimation])
        let starts = try XCTUnwrap(endpoints[0].values as? [NSValue]).map(\.cgPointValue.x)
        let ends = try XCTUnwrap(endpoints[1].values as? [NSValue]).map(\.cgPointValue.x)
        XCTAssertLessThanOrEqual(starts[1], 0)
        XCTAssertGreaterThanOrEqual(ends[0], 1)
        XCTAssertEqual(starts[1] - starts[0], 1, accuracy: 0.001)
        XCTAssertEqual(ends[1] - ends[0], 1, accuracy: 0.001)
    }

    func testMissingGradientRestartsAfterWindowReturnWithoutChangingStyle() throws {
        let host = UIWindow(frame: CGRect(x: 0, y: 0, width: 240, height: 64))
        let label = LYGlyphTextGradientLabel(frame: host.bounds)
        host.addSubview(label)
        label.respectsReduceMotion = false
        label.text = "Flow"
        label.gradientStyle = .init(colors: [.red, .yellow, .red], motion: .flowing(duration: 4))
        label.layoutIfNeeded()
        let effects = label.effects
        let key = GradientAnimation.key
        XCTAssertNotNil(effects.gradientLayer.animation(forKey: key))
        let rasterCount = effects.rasterBuildCount
        label.removeFromSuperview()
        effects.gradientLayer.removeAnimation(forKey: key)
        host.addSubview(label)
        label.layoutIfNeeded()
        let restored = try XCTUnwrap(effects.gradientLayer.animation(forKey: key))
        XCTAssertEqual(restored.duration, 4)
        label.setNeedsLayout()
        label.layoutIfNeeded()
        XCTAssertEqual(effects.gradientLayer.animation(forKey: key)?.beginTime, restored.beginTime)
        XCTAssertEqual(effects.animationInstallCount, 2)
        XCTAssertEqual(effects.rasterBuildCount, rasterCount)
    }

    func testOnlyMissingMotionRestartsWhenPlaybackIsAllowed() throws {
        let host = UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 36))
        let label = LYGlyphTextGradientMarqueeLabel(frame: host.bounds)
        host.addSubview(label)
        label.respectsReduceMotion = false
        label.text = "A display title long enough to scroll"
        label.gradientStyle = .init(colors: [.red, .blue], motion: .flowing(duration: 2))
        label.layoutIfNeeded()
        let effects = label.effects
        let key = GradientAnimation.key
        let flow = try XCTUnwrap(effects.gradientLayer.animation(forKey: key))
        label.pauseMotion()
        effects.content.removeAnimation(forKey: "position.x")
        label.layoutIfNeeded()
        XCTAssertNil(effects.content.animation(forKey: "position.x"))
        label.resumeMotion()
        label.layoutIfNeeded()
        let scroll = try XCTUnwrap(effects.content.animation(forKey: "position.x"))
        XCTAssertEqual(effects.gradientLayer.animation(forKey: key)?.beginTime, flow.beginTime)
        label.isHidden = true
        effects.gradientLayer.removeAnimation(forKey: key)
        label.layoutIfNeeded()
        XCTAssertNil(effects.gradientLayer.animation(forKey: key))
        label.isHidden = false
        label.layoutIfNeeded()
        XCTAssertNotNil(effects.gradientLayer.animation(forKey: key))
        XCTAssertEqual(effects.content.animation(forKey: "position.x")?.beginTime, scroll.beginTime)
        XCTAssertEqual(effects.animationInstallCount, 4)
        label.prepareForReuse()
        label.layoutIfNeeded()
        XCTAssertNil(effects.gradientLayer.animation(forKey: key))
        XCTAssertNil(effects.content.animation(forKey: "position.x"))
    }

    func testMissingAnimationsStayStoppedUntilSystemAndUserAllowMotion() {
        let host = UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 36))
        let label = LYGlyphTextGradientMarqueeLabel(frame: host.bounds)
        host.addSubview(label)
        label.respectsReduceMotion = false
        label.text = "A very long title for the marquee"
        let style = LYGlyphTextGradientStyle(colors: [.red, .blue], motion: .flowing(duration: 2))
        label.gradientStyle = style
        label.layoutIfNeeded()
        let effects = label.effects
        let key = GradientAnimation.key
        func verifyMotion(_ expected: Bool, file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertEqual(effects.gradientLayer.animation(forKey: key) != nil, expected, file: file, line: line)
            XCTAssertEqual(effects.content.animation(forKey: "position.x") != nil, expected, file: file, line: line)
        }
        verifyMotion(true)
        for _ in 0 ..< 3 {
            label.removeFromSuperview()
            label.pauseMotion()
            effects.gradientLayer.removeAllAnimations()
            effects.content.removeAllAnimations()
            host.addSubview(label)
            label.layoutIfNeeded()
            verifyMotion(false)
            label.resumeMotion()
            label.layoutIfNeeded()
            verifyMotion(true)
        }
        effects.update(label: label, gradient: style, marquee: label.marqueeConfiguration, motion: .disabled)
        verifyMotion(false)
        XCTAssertNotNil(effects.gradientLayer.colors)
        label.setNeedsLayout()
        label.layoutIfNeeded()
        verifyMotion(true)
        label.text = ""
        label.layoutIfNeeded()
        verifyMotion(false)
        label.text = "Hi"
        label.gradientStyle = .init(colors: [.red, .blue])
        label.layoutIfNeeded()
        verifyMotion(false)
        label.gradientStyle = style
        label.layoutIfNeeded()
        XCTAssertNotNil(effects.gradientLayer.animation(forKey: key))
        XCTAssertNil(effects.content.animation(forKey: "position.x"))
    }

    func testWindowDetachFreezesAndReuseClearsLayerState() {
        let label = LYGlyphTextGradientMarqueeLabel(frame: CGRect(x: 0, y: 0, width: 110, height: 36))
        let host = UIWindow(frame: CGRect(x: 0, y: 0, width: 220, height: 120))
        host.addSubview(label)
        label.respectsReduceMotion = false
        label.text = "A display title long enough to scroll"
        label.gradientStyle = .init(colors: [.red, .blue], motion: .flowing(duration: 2))
        label.layoutIfNeeded()
        let key = "position.x"
        let start = label.effects.content.animation(forKey: key)?.beginTime
        XCTAssertNotNil(start)
        label.removeFromSuperview()
        XCTAssertEqual(label.effects.content.speed, 0)
        host.addSubview(label)
        label.layoutIfNeeded()
        XCTAssertEqual(label.effects.content.speed, 1)
        XCTAssertEqual(label.effects.content.animation(forKey: key)?.beginTime, start)
        label.prepareForReuse()
        XCTAssertEqual(label.effects.content.beginTime, 0)
        XCTAssertEqual(label.effects.content.timeOffset, 0)
        XCTAssertNil(label.effects.content.animation(forKey: key))
        XCTAssertTrue(label.respectsReduceMotion)
    }

    private func nontransparentRows(in image: CGImage) throws -> [Int] {
        let pixels = try EffectPixels(image)
        return (0 ..< pixels.height).filter { y in
            (0 ..< pixels.width).contains { pixels.isVisible(x: $0, y: y) }
        }
    }

    func testCombinedMotionCanBeConfiguredIndependently() {
        let label = LYGlyphTextGradientMarqueeLabel(frame: CGRect(x: 0, y: 0, width: 110, height: 36))
        label.text = "A long label with two motion effects 👋"
        let flowing = LYGlyphTextGradientStyle(colors: [.systemRed, .systemBlue], motion: .flowing(duration: 2))
        label.effects.update(label: label, gradient: flowing, marquee: .init(), motion: .running)
        XCTAssertNotNil(label.effects.content.animation(forKey: "position.x"))
        XCTAssertNotNil(label.effects.gradientLayer.animation(forKey: GradientAnimation.key))
        label.effects.update(label: label, gradient: flowing, marquee: nil, motion: .running)
        XCTAssertNil(label.effects.content.animation(forKey: "position.x"))
        XCTAssertNotNil(label.effects.gradientLayer.animation(forKey: GradientAnimation.key))
        label.effects.update(label: label, gradient: flowing, marquee: .init(), motion: .disabled)
        XCTAssertNil(label.effects.content.animation(forKey: "position.x"))
        XCTAssertNil(label.effects.gradientLayer.animation(forKey: GradientAnimation.key))
    }
}

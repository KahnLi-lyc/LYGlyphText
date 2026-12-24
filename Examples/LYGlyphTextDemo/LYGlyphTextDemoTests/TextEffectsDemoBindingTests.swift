@testable import LYGlyphText
@testable import LYGlyphTextDemo
import UIKit
import XCTest

@MainActor
final class TextEffectsDemoBindingTests: XCTestCase {
    func testSceneReactivationRepairsLostFlowAndHonorsManualPause() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let host = UIWindow(windowScene: scene)
        let controller = UIViewController()
        host.rootViewController = controller
        host.isHidden = false
        defer { host.isHidden = true }
        let label = LYGlyphTextGradientLabel(frame: CGRect(x: 0, y: 0, width: 150, height: 40))
        label.respectsReduceMotion = false
        label.text = "Flow"
        label.gradientStyle = .init(colors: [.red, .yellow, .red], motion: .flowing(duration: 4))
        controller.view.addSubview(label)
        label.layoutIfNeeded()
        let effects = label.effects
        let center = NotificationCenter.default
        let key = GradientAnimation.key
        XCTAssertNotNil(effects.gradientLayer.animation(forKey: key))
        for manualPause in [false, true] {
            center.post(name: UIScene.willDeactivateNotification, object: scene)
            XCTAssertEqual(effects.content.speed, 0)
            effects.gradientLayer.removeAnimation(forKey: key)
            if manualPause { label.pauseMotion() }
            label.layoutIfNeeded()
            XCTAssertNil(effects.gradientLayer.animation(forKey: key))
            center.post(name: UIScene.didActivateNotification, object: scene)
            label.layoutIfNeeded()
            if manualPause {
                XCTAssertNil(effects.gradientLayer.animation(forKey: key))
                label.resumeMotion()
                label.layoutIfNeeded()
            }
            XCTAssertEqual(effects.content.speed, 1)
            XCTAssertNotNil(effects.gradientLayer.animation(forKey: key))
        }
        XCTAssertEqual(effects.animationInstallCount, 3)
    }

    func testChangingDemoPaletteAndMotionDoesNotRebindText() throws {
        let demo = TextEffectsDemoController()
        let host = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        host.rootViewController = demo
        host.isHidden = false
        defer { host.isHidden = true }
        host.layoutIfNeeded()
        demo.view.layoutIfNeeded()
        let views = descendants(of: demo.view)
        let palette = try XCTUnwrap(
            views
                .first { $0.accessibilityIdentifier == "textEffectsPalette" } as? UISegmentedControl
        )
        let motion = try XCTUnwrap(
            views
                .first { $0.accessibilityIdentifier == "textEffectsMotion" } as? UISegmentedControl
        )
        let label = try XCTUnwrap(
            views
                .first { $0.accessibilityIdentifier == "gradientPreview" && !$0.isHidden } as? LYGlyphTextGradientLabel
        )
        label.layoutIfNeeded()
        XCTAssertTrue(label.effects.isRendering)
        let input = label.effects.inputBuildCount
        let raster = label.effects.rasterBuildCount
        for control in [palette, motion] {
            control.selectedSegmentIndex = 1
            control.sendActions(for: .valueChanged)
            demo.view.layoutIfNeeded()
            label.layoutIfNeeded()
            XCTAssertEqual(label.effects.inputBuildCount, input)
            XCTAssertEqual(label.effects.rasterBuildCount, raster)
        }
        let combined = try XCTUnwrap(
            views
                .first { $0.accessibilityIdentifier == "combinedPreview" && !$0.isHidden
                } as? LYGlyphTextGradientMarqueeLabel
        )
        let boundText = combined.text
        let table = try XCTUnwrap(views.first { $0.accessibilityIdentifier == "textEffectsPreviews" } as? UITableView)
        XCTAssertNotNil(boundText)
        table.contentOffset.y = 30 * 76
        table.layoutIfNeeded()
        let reused = table.visibleCells.flatMap { descendants(of: $0) }
            .compactMap { $0 as? LYGlyphTextGradientMarqueeLabel }.filter { !$0.isHidden }
        XCTAssertFalse(reused.isEmpty)
        XCTAssertTrue(reused.allSatisfy { $0.text?.isEmpty == false })
    }

    private func descendants(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }
}

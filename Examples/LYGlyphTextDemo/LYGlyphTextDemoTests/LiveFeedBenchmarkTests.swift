@testable import LYGlyphText
@testable import LYGlyphTextDemo
import UIKit
import XCTest

@MainActor
final class LiveFeedBenchmarkTests: XCTestCase {
    func testRealtimeInsertionWhileScrolling() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let original = scene.keyWindow
        defer {
            window.isHidden = true
            original?.makeKey()
        }
        for prepares in [false, true] {
            let controller = try LiveFeedController(frameLimit: 150, enablesPreparation: prepares)
            MeasurementCounters.reset()
            window.rootViewController = controller
            window.makeKeyAndVisible()
            let deadline = Date().addingTimeInterval(20)
            while controller.report == nil, Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            }
            controller.stop()
            let report = try XCTUnwrap(controller.report)
            XCTAssertEqual(report.inserted, 24)
            XCTAssertGreaterThan(report.visible, 0)
            XCTAssertGreaterThan(report.attachmentAllocations, 0)
            XCTAssertLessThanOrEqual(report.maxConcurrentPreparations, 2)
            XCTAssertGreaterThan(MeasurementCounters.fullLayoutBuilds, 0)
            if prepares {
                XCTAssertGreaterThan(report.preparedBinds, 0)
            } else {
                XCTAssertEqual(report.preparedBinds, 0)
            }
            let data = try JSONEncoder().encode(report)
            print(
                "LIVE-FEED-PREPARATION=\(prepares) FULL=\(MeasurementCounters.fullLayoutBuilds) \(String(decoding: data, as: UTF8.self))"
            )
        }
    }
}

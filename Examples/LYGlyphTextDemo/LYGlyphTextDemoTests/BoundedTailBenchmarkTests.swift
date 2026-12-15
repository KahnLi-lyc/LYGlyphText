@testable import LYGlyphText
import UIKit
import XCTest

@MainActor
final class BoundedTailBenchmarkTests: XCTestCase {
    private struct Sample: Encodable {
        let round: Int
        let utf16Length: Int
        let lineLimit: Int
        let mode: String
        let nanoseconds: [UInt64]
        let p50: UInt64
        let p95: UInt64
    }

    func testPairedFirstLayout() throws {
        #if DEBUG
            let iterations = 3
        #else
            let iterations = 30
        #endif
        let fragment = Array("中英 Mixed title and multiple words. ".utf16)
        let scenarios = [96, 1000, 5000, 20000].flatMap { length in [1, 3].map { (length, $0) } }
            + [(5000, 0), (20000, 0)]
        var report: [Sample] = []
        for (length, limit) in scenarios {
            let source = String(decoding: (0 ..< length).map { fragment[$0 % fragment.count] }, as: UTF16.self)
            let document = try LYGlyphTextDocument(attributedText: NSAttributedString(
                string: source, attributes: [.font: UIFont.systemFont(ofSize: 17)]
            ))
            for round in 1 ... 3 {
                var full: [UInt64] = []
                var bounded: [UInt64] = []
                for iteration in 0 ..< iterations {
                    for usesBounded in (round + iteration).isMultiple(of: 2) ? [false, true] : [true, false] {
                        let elapsed = autoreleasepool {
                            let start = DispatchTime.now().uptimeNanoseconds
                            let layout = ResolvedText(document: document, traits: .init()).layout(
                                width: 280, insets: .zero, scale: 3, numberOfLines: limit,
                                allowsBoundedTailFrame: usesBounded
                            )
                            let nanoseconds = DispatchTime.now().uptimeNanoseconds - start
                            XCTAssertGreaterThan(layout.size.height, 0)
                            return nanoseconds
                        }
                        if usesBounded { bounded.append(elapsed) } else { full.append(elapsed) }
                    }
                }
                for (mode, times) in [("full", full), ("bounded", bounded)] {
                    let sorted = times.sorted()
                    report.append(Sample(
                        round: round, utf16Length: length, lineLimit: limit, mode: mode, nanoseconds: times,
                        p50: sorted[(iterations + 1) / 2 - 1], p95: sorted[Int(ceil(Double(iterations) * 0.95)) - 1]
                    ))
                }
            }
        }
        let attachment = try XCTAttachment(data: JSONEncoder().encode(report), uniformTypeIdentifier: "public.json")
        attachment.name = "bounded-tail-benchmark.json"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

import CoreText
@testable import LYGlyphText
import UIKit
import XCTest

@MainActor
final class BoundedTailLayoutTests: XCTestCase {
    func testBoundedFrameMatchesFullLayout() throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 12, height: 12)).image {
            $0.fill(CGRect(x: 0, y: 0, width: 12, height: 12))
        }
        let token = LYGlyphTextTruncationToken(
            pieces: [.text("…全文"), .image(image, size: CGSize(width: 12, height: 12))], actionID: "more"
        )
        let scenarios = [
            ("中英 Mixed 👨‍👩‍👧‍👦 text words ", false, false),
            ("مرحبا بالعالم RTL ไทย 日本語 ", true, false),
            ("中英 Mixed text\n\nIndented next paragraph ", false, true),
            ("العربية English\r\n\u{2028}سطر جديد ", true, true)
        ]
        for (body, rtl, multiline) in scenarios {
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .natural
            paragraph.baseWritingDirection = rtl ? .rightToLeft : .leftToRight
            paragraph.firstLineHeadIndent = 13
            paragraph.headIndent = 7
            paragraph.tailIndent = -6
            paragraph.lineSpacing = 3
            if multiline { paragraph.paragraphSpacing = 11 }
            let text = NSMutableAttributedString(
                string: "A\u{FFFC} " + String(repeating: body, count: 180),
                attributes: [.font: UIFont.systemFont(ofSize: 17), .paragraphStyle: paragraph]
            )
            text.addAttribute(.font, value: UIFont.boldSystemFont(ofSize: 24), range: NSRange(location: 3, length: 2))
            let document = try LYGlyphTextDocument(
                attributedText: text,
                attachments: [1: .init(id: "badge", image: image, size: CGSize(width: 18, height: 20))],
                actions: [.init(actionID: "name", range: NSRange(location: 0, length: 3))]
            )
            let resolved = ResolvedText(
                document: document,
                traits: UITraitCollection(layoutDirection: rtl ? .rightToLeft : .leftToRight)
            )
            let insets = UIEdgeInsets(top: 5, left: 4, bottom: 6, right: 8)
            for scale in [CGFloat(2), 3] {
                for limit in 1 ... 3 {
                    XCTAssertNotNil(resolved.boundedTailFrame(width: 138, scale: scale, lineLimit: limit))
                    let full = resolved.layout(
                        width: 150, insets: insets, scale: scale, numberOfLines: limit, truncationToken: token,
                        allowsBoundedTailFrame: false
                    )
                    let bounded = resolved.layout(
                        width: 150, insets: insets, scale: scale, numberOfLines: limit, truncationToken: token
                    )
                    try compare(bounded, full, limit: limit)
                }
            }
        }
    }

    func testBoundedSearchFallsBackWhenItCannotProveOverflow() throws {
        let text = String(repeating: "i", count: 1024)
        let font = UIFont.systemFont(ofSize: 12)
        let document = try LYGlyphTextDocument(attributedText: NSAttributedString(
            string: text,
            attributes: [.font: font]
        ))
        let resolved = ResolvedText(document: document, traits: .init())
        XCTAssertNil(resolved.boundedTailFrame(width: 30000, scale: 2, lineLimit: 1))
        XCTAssertNil(resolved.boundedTailFrame(width: 150, scale: 2, lineLimit: 4))
        let layout = resolved.layout(
            width: 30000,
            insets: .zero,
            scale: 2,
            numberOfLines: 1,
            allowsBoundedTailFrame: true
        )
        XCTAssertFalse(layout.didTruncate)
        XCTAssertEqual(layout.lines.first?.visibleSourceRanges, [NSRange(location: 0, length: 1024)])
    }

    private func compare(_ layout: LYGlyphTextLayout, _ full: LYGlyphTextLayout, limit: Int) throws {
        XCTAssertTrue(layout.didTruncate)
        XCTAssertEqual(layout.size, full.size)
        XCTAssertEqual(layout.lines.count, limit)
        XCTAssertEqual(layout.lines.map(\.visibleSourceRanges), full.lines.map(\.visibleSourceRanges))
        XCTAssertEqual(layout.lines.map(\.truncationTokenRange), full.lines.map(\.truncationTokenRange))
        for (line, reference) in zip(layout.lines, full.lines) {
            XCTAssertEqual(line.baseline.x, reference.baseline.x, accuracy: 0.001)
            XCTAssertEqual(line.baseline.y, reference.baseline.y, accuracy: 0.001)
            XCTAssertEqual(CTLineGetStringRange(line.text).location, CTLineGetStringRange(reference.text).location)
            XCTAssertEqual(CTLineGetStringRange(line.text).length, CTLineGetStringRange(reference.text).length)
        }
        XCTAssertFalse(full.attachments.isEmpty)
        XCTAssertEqual(layout.attachments.map(\.sourceLocation), full.attachments.map(\.sourceLocation))
        compareRects(layout.attachments.map(\.rect), full.attachments.map(\.rect))
        let token = try XCTUnwrap(layout.truncationToken)
        let referenceToken = try XCTUnwrap(full.truncationToken)
        XCTAssertEqual(token.text, referenceToken.text)
        XCTAssertEqual(token.actionID, referenceToken.actionID)
        compareRects(token.rects, referenceToken.rects)
        compareRects(token.images.map(\.rect), referenceToken.images.map(\.rect))

        let bounds = CGRect(origin: .zero, size: full.size)
        let hits = ActionGeometry(layout: layout, bounds: bounds, configuration: .init())
        let referenceHits = ActionGeometry(layout: full, bounds: bounds, configuration: .init())
        XCTAssertEqual(hits.entries.map(\.action.actionID), ["name", "more"])
        XCTAssertEqual(hits.entries.map(\.action.actionID), referenceHits.entries.map(\.action.actionID))
        for (value, reference) in zip(hits.entries, referenceHits.entries) {
            compareRects(value.rects, reference.rects)
            for rect in reference.rects {
                let center = CGPoint(x: rect.midX, y: rect.midY)
                XCTAssertEqual(hits.hit(at: center)?.action.actionID, reference.action.actionID)
            }
        }
    }

    private func compareRects(_ actual: [CGRect], _ expected: [CGRect]) {
        XCTAssertEqual(actual.count, expected.count)
        for (a, b) in zip(actual, expected) {
            XCTAssertEqual(a.minX, b.minX, accuracy: 0.001)
            XCTAssertEqual(a.minY, b.minY, accuracy: 0.001)
            XCTAssertEqual(a.width, b.width, accuracy: 0.001)
            XCTAssertEqual(a.height, b.height, accuracy: 0.001)
        }
    }
}

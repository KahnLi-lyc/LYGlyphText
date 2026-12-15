@testable import LYGlyphText
import UIKit
import XCTest

@MainActor
final class TextEffectRasterTests: XCTestCase {
    private let size = CGSize(width: 340, height: 70)

    func testEachEmojiPreservesColorAndOrdinaryTextStaysInMask() throws {
        for emoji in ["👨‍👩‍👧‍👦", "👍🏽", "🇸🇬", "❤️", "1️⃣"] {
            let value = try raster("中 Ab 12 \(emoji) Z")
            let mask = try EffectPixels(XCTUnwrap(value.glyphs))
            let colors = try EffectPixels(XCTUnwrap(value.colorGlyphs))
            XCTAssertGreaterThan(mask.visiblePixelCount, 100, emoji)
            XCTAssertGreaterThan(colors.chromaticPixelCount, 30, emoji)
            XCTAssertGreaterThan(try XCTUnwrap(colors.occupiedColumns.first), 95, emoji)
            XCTAssertLessThan(
                try XCTUnwrap(colors.occupiedColumns.last),
                try XCTUnwrap(mask.occupiedColumns.last),
                emoji
            )
        }
        let plain = try raster("中 Ab 12 ♥︎ かな")
        XCTAssertNotNil(plain.glyphs)
        XCTAssertNil(plain.colorGlyphs)
    }

    func testEmojiMappingSurvivesMiddleAndHeadTruncation() throws {
        for mode in [LYGlyphTextConfiguration.TruncationMode.head, .middle] {
            let value = try raster("ABC " + String(repeating: "wide ", count: 20) + "👍🏽 🇸🇬", mode: mode)
            let colors = try EffectPixels(XCTUnwrap(value.colorGlyphs))
            XCTAssertGreaterThan(colors.chromaticPixelCount, 100)
            XCTAssertNotNil(value.glyphs)
        }
    }

    func testAttributeMatrixKeepsGeometryAndPaintsSupportedDecorations() throws {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .right
        let shadow = NSShadow()
        shadow.shadowColor = UIColor.black
        shadow.shadowBlurRadius = 0
        shadow.shadowOffset = CGSize(width: 0, height: 16)

        let label = UILabel()
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.boldSystemFont(ofSize: 31), .foregroundColor: UIColor.red,
            .backgroundColor: UIColor.yellow, .kern: 4, .baselineOffset: 5,
            .paragraphStyle: paragraph, .underlineStyle: NSUnderlineStyle.patternDash.union(.single).rawValue,
            .underlineColor: UIColor.blue, .strikethroughStyle: NSUnderlineStyle.single.rawValue,
            .strikethroughColor: UIColor.magenta, .shadow: shadow,
            .strokeWidth: -3, .strokeColor: UIColor.green
        ]
        let unknown = NSAttributedString.Key("Example.unsupported")
        label.attributedText = NSAttributedString(
            string: "Style",
            attributes: attributes.merging([unknown: "ignored"]) {
                old, _ in old
            }
        )
        let text = LabelTextRaster.attributedText(for: label, scrolling: false)
        let document = try LYGlyphTextDocument(attributedText: text)
        let run = try XCTUnwrap(document.styleRuns.first)
        XCTAssertEqual(run.font, attributes[.font] as? UIFont)
        XCTAssertEqual(run.color, .red)
        XCTAssertEqual(run.background, .yellow)
        XCTAssertEqual(run.kern, 4)
        XCTAssertEqual(run.baselineOffset, 5)
        XCTAssertEqual(run.paragraph.alignment, .right)
        XCTAssertEqual(run.underlineColor, .blue)
        XCTAssertEqual(run.strikethroughColor, .magenta)
        XCTAssertEqual(run.strokeColor, .green)
        XCTAssertEqual(run.strokeWidth, -3)
        XCTAssertNotNil(run.shadow)

        let exact = try raster("Style", attributes: attributes, gradient: true)
        let withUnknown = try raster("Style", attributes: text.attributes(at: 0, effectiveRange: nil))
        let mask = try EffectPixels(XCTUnwrap(exact.glyphs))
        let matchingMask = try EffectPixels(XCTUnwrap(withUnknown.glyphs))
        XCTAssertEqual(mask.bytes, matchingMask.bytes)
        XCTAssertGreaterThan(try XCTUnwrap(mask.occupiedColumns.first), 220)
        let decorations = try EffectPixels(XCTUnwrap(exact.decorations))
        XCTAssertGreaterThan(decorations.count(red: 255, green: 255, blue: 0), 50)
        XCTAssertGreaterThan(decorations.count(red: 0, green: 0, blue: 255), 5)
        XCTAssertGreaterThan(decorations.count(red: 255, green: 0, blue: 255), 5)
        let ordinary = try raster("Style", attributes: attributes, gradient: false)
        let pixels = try EffectPixels(XCTUnwrap(ordinary.glyphs))
        XCTAssertGreaterThan(pixels.count(red: 255, green: 0, blue: 0), 20)
        XCTAssertGreaterThan(pixels.count(red: 0, green: 255, blue: 0), 5)
        XCTAssertGreaterThan(pixels.count(red: 0, green: 0, blue: 0), 5)
    }

    func testCroppedOverlaysMatchFullSurfacesAtEachScale() throws {
        for scale in [CGFloat(1), 2, 3] {
            for rtl in [false, true] {
                let paragraph = NSMutableParagraphStyle()
                paragraph.alignment = rtl ? .right : .left
                paragraph.baseWritingDirection = rtl ? .rightToLeft : .leftToRight
                let text = NSMutableAttributedString(
                    string: rtl ? "مرحبا ❤️ 🇸🇬 👍🏽" : "中英 👨‍👩‍👧‍👦 👍🏽",
                    attributes: [.font: UIFont.systemFont(ofSize: 26), .paragraphStyle: paragraph]
                )
                text.append(NSAttributedString(string: " VIP", attributes: [
                    .font: UIFont.systemFont(ofSize: 26), .paragraphStyle: paragraph,
                    .backgroundColor: UIColor.yellow, .underlineStyle: NSUnderlineStyle.double.rawValue,
                    .strikethroughStyle: NSUnderlineStyle.patternDot.union(.single).rawValue
                ]))
                let document = try LYGlyphTextDocument(attributedText: text)
                let layout = ResolvedText(document: document, traits: UITraitCollection(userInterfaceStyle: .light))
                    .layout(width: size.width, insets: .zero, scale: scale, numberOfLines: 1)
                for height in [size.height, 19] {
                    let viewport = CGSize(width: size.width, height: height)
                    let full = LabelTextRaster(
                        layout: layout, source: text.string, size: viewport, scale: scale,
                        gradient: true, alignment: .center, cropsOverlays: false
                    )
                    let cropped = LabelTextRaster(
                        layout: layout, source: text.string, size: viewport, scale: scale,
                        gradient: true, alignment: .center
                    )
                    let pairs = [
                        (full.colorSurface, cropped.colorSurface),
                        (full.decorationSurface, cropped.decorationSurface)
                    ]
                    for (index, pair) in pairs.enumerated() {
                        let fullSurface = try XCTUnwrap(pair.0)
                        let reconstructed = try reassemble(pair.1, size: viewport, scale: scale)
                        let actual = try EffectPixels(reconstructed)
                        let expected = try EffectPixels(fullSurface.image)
                        XCTAssertTrue(
                            actual.bytes == expected.bytes,
                            "scale \(scale) RTL \(rtl) viewport \(height) overlay \(index)"
                        )
                        if height == size.height {
                            let crop = try XCTUnwrap(pair.1)
                            XCTAssertLessThan(
                                crop.image.bytesPerRow * crop.image.height,
                                fullSurface.image.bytesPerRow * fullSurface.image.height
                            )
                        }
                    }
                }
            }
        }
    }

    func testEmojiShadowUsesFullSurface() throws {
        let shadow = NSShadow()
        shadow.shadowColor = UIColor.black
        shadow.shadowBlurRadius = 4
        shadow.shadowOffset = CGSize(width: 2, height: 6)
        let result = try raster("中 👍🏽 End", attributes: [.shadow: shadow], cropsOverlays: true)
        XCTAssertEqual(result.colorSurface?.frame, CGRect(origin: .zero, size: size))
    }

    private func reassemble(_ surface: LabelTextRaster.Surface?, size: CGSize, scale: CGFloat) throws -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        return try XCTUnwrap(UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            if let surface {
                renderer.cgContext.interpolationQuality = .none
                UIImage(cgImage: surface.image, scale: scale, orientation: .up).draw(at: surface.frame.origin)
            }
        }.cgImage)
    }

    private func raster(
        _ text: String, attributes: [NSAttributedString.Key: Any] = [:],
        mode: LYGlyphTextConfiguration.TruncationMode = .tail, gradient: Bool = true, cropsOverlays: Bool = false
    ) throws -> LabelTextRaster {
        var attributes = attributes
        attributes[.font] = attributes[.font] ?? UIFont.systemFont(ofSize: 32)
        let source = NSAttributedString(string: text, attributes: attributes)
        let document = try LYGlyphTextDocument(attributedText: source)
        let layout = ResolvedText(document: document, traits: UITraitCollection(userInterfaceStyle: .light)).layout(
            width: size.width, insets: .zero, scale: 1, numberOfLines: 1, truncationMode: mode
        )
        return LabelTextRaster(
            layout: layout,
            source: text,
            size: size,
            scale: 1,
            gradient: gradient,
            alignment: .center, cropsOverlays: cropsOverlays
        )
    }
}

struct EffectPixels {
    let bytes: [UInt8]
    let width: Int
    let height: Int

    init(_ image: CGImage) throws {
        width = image.width
        height = image.height
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(
                data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        bytes = pixels
    }

    func isVisible(x: Int, y: Int) -> Bool {
        bytes[(y * width + x) * 4 + 3] > 35
    }

    var occupiedColumns: [Int] {
        (0 ..< width).filter { x in (0 ..< height).contains { isVisible(x: x, y: $0) } }
    }

    var visiblePixelCount: Int {
        stride(from: 3, to: bytes.count, by: 4).count { bytes[$0] > 35 }
    }

    var chromaticPixelCount: Int {
        stride(from: 0, to: bytes.count, by: 4).count { index in
            let rgb = bytes[index ..< index + 3]
            return bytes[index + 3] > 80 && (Int(rgb.max() ?? 0) - Int(rgb.min() ?? 0)) > 25
        }
    }

    func count(red: Int, green: Int, blue: Int) -> Int {
        stride(from: 0, to: bytes.count, by: 4).count {
            bytes[$0 + 3] > 235 && abs(Int(bytes[$0]) - red) < 18
                && abs(Int(bytes[$0 + 1]) - green) < 18 && abs(Int(bytes[$0 + 2]) - blue) < 18
        }
    }
}

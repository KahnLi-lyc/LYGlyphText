import CoreText
import UIKit

/// 普通文字与彩色字形共用最终排版，两张位图只在输入变化时更新。
@MainActor
struct LabelTextRaster {
    let glyphs: CGImage?
    let colorGlyphs: CGImage?

    static func attributedText(
        for label: UILabel, gradient: Bool, scrolling: Bool
    ) -> NSAttributedString {
        let result = NSMutableAttributedString(
            attributedString: label.attributedText ?? NSAttributedString(string: label.text ?? "")
        )
        let range = NSRange(location: 0, length: result.length)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = scrolling ? .left : label.textAlignment
        if paragraph.alignment == .natural {
            paragraph.alignment = label.effectiveUserInterfaceLayoutDirection == .rightToLeft ? .right : .left
        }
        paragraph.lineBreakMode = label.lineBreakMode
        let source = NSAttributedString(attributedString: result)
        source.enumerateAttributes(in: range) { attributes, run, _ in
            if attributes[.font] == nil, let font = label.font {
                result.addAttribute(.font, value: font, range: run)
            }
            if gradient || attributes[.foregroundColor] == nil {
                let color = gradient ? UIColor.black : label.textColor ?? .label
                result.addAttribute(.foregroundColor, value: color, range: run)
            }
            if let existing = attributes[.paragraphStyle] as? NSParagraphStyle,
               let copy = existing.mutableCopy() as? NSMutableParagraphStyle
            {
                if scrolling { copy.alignment = .left }
                result.addAttribute(.paragraphStyle, value: copy, range: run)
            } else {
                result.addAttribute(.paragraphStyle, value: paragraph, range: run)
            }
        }
        return result
    }

    init(
        layout: LYGlyphTextLayout, size: CGSize, scale: CGFloat, gradient: Bool
    ) {
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = scale
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let verticalOffset = max(0, (size.height - layout.size.height) / 2)
        if !gradient {
            glyphs = renderer.image { rendering in
                let context = rendering.cgContext
                context.translateBy(x: 0, y: verticalOffset)
                layout.draw(in: context)
            }.cgImage
            colorGlyphs = nil
            return
        }
        var normal: [(CGPoint, CTRun)] = []
        var color: [(CGPoint, CTRun)] = []
        for line in layout.lines {
            let origin = CGPoint(x: line.baseline.x, y: size.height - line.baseline.y - verticalOffset)
            for run in CTLineGetGlyphRuns(line.text) as? [CTRun] ?? [] {
                let attributes = CTRunGetAttributes(run) as NSDictionary
                if let font = attributes[kCTFontAttributeName] as! CTFont?,
                   CTFontGetSymbolicTraits(font).contains(.traitColorGlyphs)
                {
                    color.append((origin, run))
                } else {
                    normal.append((origin, run))
                }
            }
        }
        func rasterize(_ runs: [(CGPoint, CTRun)]) -> CGImage? {
            guard !runs.isEmpty else { return nil }
            return renderer.image { rendering in
                let context = rendering.cgContext
                context.translateBy(x: 0, y: size.height)
                context.scaleBy(x: 1, y: -1)
                context.textMatrix = .identity
                for (origin, run) in runs {
                    context.textPosition = origin
                    CTRunDraw(run, context, CFRange(location: 0, length: 0))
                }
            }.cgImage
        }
        glyphs = rasterize(normal)
        colorGlyphs = rasterize(color)
    }
}

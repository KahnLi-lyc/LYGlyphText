import CoreText
import UIKit

/// 普通字形和原色字形共用最终排版。
@MainActor
struct LabelTextRaster {
    enum VerticalAlignment: Equatable {
        case top
        case center
        case bottom

        init(_ mode: UIView.ContentMode) {
            switch mode {
            case .top, .topLeft, .topRight: self = .top
            case .bottom, .bottomLeft, .bottomRight: self = .bottom
            default: self = .center
            }
        }

        func offset(in height: CGFloat, textHeight: CGFloat) -> CGFloat {
            let space = max(0, height - textHeight)
            switch self {
            case .top: return 0
            case .center: return space / 2
            case .bottom: return space
            }
        }
    }

    struct Surface {
        let image: CGImage
        let frame: CGRect
    }

    let glyphs: CGImage?
    let colorSurface: Surface?
    let decorationSurface: Surface?

    var colorGlyphs: CGImage? {
        colorSurface?.image
    }

    var decorations: CGImage? {
        decorationSurface?.image
    }

    static func attributedText(for label: UILabel, scrolling: Bool) -> NSAttributedString {
        let source = label.attributedText ?? NSAttributedString(string: label.text ?? "")
        let result = NSMutableAttributedString(attributedString: source)
        let range = NSRange(location: 0, length: result.length)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = scrolling ? .left : label.textAlignment
        if paragraph.alignment == .natural {
            paragraph.alignment = label.effectiveUserInterfaceLayoutDirection == .rightToLeft ? .right : .left
        }
        source.enumerateAttributes(in: range) { attributes, run, _ in
            if attributes[.font] == nil, let font = label.font {
                result.addAttribute(.font, value: font, range: run)
            }
            if attributes[.foregroundColor] == nil {
                result.addAttribute(.foregroundColor, value: label.textColor ?? .label, range: run)
            }
            if let existing = attributes[.paragraphStyle] as? NSParagraphStyle {
                if scrolling, let copy = existing.mutableCopy() as? NSMutableParagraphStyle {
                    copy.alignment = .left
                    result.addAttribute(.paragraphStyle, value: copy, range: run)
                }
            } else {
                result.addAttribute(.paragraphStyle, value: paragraph, range: run)
            }
        }
        return result
    }

    init(
        layout: LYGlyphTextLayout, source: String, size: CGSize, scale: CGFloat, gradient: Bool,
        alignment: VerticalAlignment, cropsOverlays: Bool = true
    ) {
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = scale
        let fullFrame = CGRect(origin: .zero, size: size)
        let verticalOffset = alignment.offset(in: size.height, textHeight: layout.size.height)
        // CALayer 会拉伸未对齐物理像素的完整位图。这种视口保留原有取样几何。
        let canCrop = cropsOverlays && [size.width, size.height].allSatisfy {
            let pixels = $0 * scale
            return abs(pixels - pixels.rounded()) < 0.000_001
        }
        func surface(frame: CGRect, draw: (CGContext) -> Void) -> Surface? {
            guard !frame.isEmpty, !frame.isNull else { return nil }
            let renderer = UIGraphicsImageRenderer(size: frame.size, format: format)
            guard let image = renderer.image(actions: { rendering in
                let context = rendering.cgContext
                context.translateBy(x: -frame.minX, y: verticalOffset - frame.minY)
                draw(context)
            }).cgImage else { return nil }
            return Surface(image: image, frame: frame)
        }

        func cropped(_ ink: CGRect) -> CGRect {
            guard [ink.minX, ink.maxX, ink.minY, ink.maxY].allSatisfy({ LayoutNumber.isSafe($0, times: scale) })
            else { return fullFrame }
            let x = (floor(ink.minX * scale) - 1) / scale
            let y = (floor((ink.minY + verticalOffset) * scale) - 1) / scale
            let maxX = (ceil(ink.maxX * scale) + 1) / scale
            let maxY = (ceil((ink.maxY + verticalOffset) * scale) + 1) / scale
            return fullFrame.intersection(CGRect(x: x, y: y, width: maxX - x, height: maxY - y))
        }

        if !gradient {
            glyphs = surface(frame: fullFrame) { layout.draw(in: $0) }?.image
            colorSurface = nil
            decorationSurface = nil
            return
        }

        let emoji = EmojiClusters(source)
        var maskRuns: [GlyphSlice] = []
        var colorRuns: [GlyphSlice] = []
        var runIndex = 0
        for line in layout.lines {
            for run in CTLineGetGlyphRuns(line.text) as? [CTRun] ?? [] {
                let paint = layout.preparedDrawing.runs[runIndex]
                runIndex += 1
                for slice in emoji.slices(run: run, line: line, paint: paint) {
                    if slice.preservesColor {
                        colorRuns.append(slice)
                    } else {
                        maskRuns.append(slice)
                    }
                }
            }
        }

        func rasterize(_ slices: [GlyphSlice], frame: CGRect) -> Surface? {
            guard !slices.isEmpty else { return nil }
            return surface(frame: frame) { context in
                for slice in slices {
                    PressedTextDrawing.drawRun(
                        slice.paint.run, range: slice.range, baseline: slice.paint.baseline, in: context,
                        color: slice.paint.color, shadow: slice.paint.shadow
                    )
                }
            }
        }
        glyphs = rasterize(maskRuns, frame: fullFrame)?.image
        let colorFrame = canCrop ? cropped(Self.colorInkBounds(colorRuns)) : fullFrame
        colorSurface = rasterize(colorRuns, frame: colorFrame)
        if layout.preparedDrawing.backgrounds.contains(where: { $0.color != nil }) ||
            !layout.backgroundShapes.isEmpty || !layout.preparedDrawing.strokes.isEmpty
        {
            let frame = canCrop ? cropped(Self.decorationInkBounds(layout)) : fullFrame
            decorationSurface = surface(frame: frame) { context in
                layout.drawBackgrounds(in: context)
                layout.preparedDrawing.drawStrokes(in: context, pressed: nil)
            }
        } else {
            decorationSurface = nil
        }
    }

    private static func colorInkBounds(_ slices: [GlyphSlice]) -> CGRect {
        var union = CGRect.null
        for slice in slices {
            let run = slice.paint.run
            var matrix = CTRunGetTextMatrix(run)
            matrix.tx = 0
            matrix.ty = 0
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard matrix.isIdentity, slice.paint.shadow == nil,
                  (attributes[kCTStrokeWidthAttributeName] as? NSNumber)?.doubleValue ?? 0 == 0
            else { return .infinite }
            // drawRun 使用相同的单位文本矩阵，并在 UIKit 上下文翻转 y 轴。
            let ink = CTRunGetImageBounds(run, nil, slice.range)
            guard !ink.isEmpty, !ink.isNull, !ink.isInfinite else { return .infinite }
            let baseline = slice.paint.baseline
            union = union.union(CGRect(
                x: baseline.x + ink.minX, y: baseline.y - ink.maxY,
                width: ink.width, height: ink.height
            ))
        }
        return union
    }

    private static func decorationInkBounds(_ layout: LYGlyphTextLayout) -> CGRect {
        var union = CGRect.null
        for background in layout.preparedDrawing.backgrounds where background.color != nil {
            union = union.union(background.ordinary.bounds)
        }
        for shape in layout.backgroundShapes where shape.fill != nil || shape.stroke != nil {
            for rect in shape.rects {
                union = union.union(rect)
            }
        }
        for group in layout.preparedDrawing.strokes {
            union = union.union(group.inkBounds)
        }
        return union
    }
}

private struct GlyphSlice {
    let paint: PressedTextDrawing.Run
    let range: CFRange
    let preservesColor: Bool
}

private struct EmojiClusters {
    /// UTF-16 范围按原文顺序排列，保留整个 Character 的范围。
    let ranges: [Range<Int>]

    init(_ source: String) {
        var ranges: [Range<Int>] = []
        var location = 0
        for character in source {
            let end = location + character.utf16.count
            if Self.usesEmojiPresentation(character) { ranges.append(location ..< end) }
            location = end
        }
        self.ranges = ranges
    }

    private static func usesEmojiPresentation(_ character: Character) -> Bool {
        let scalars = character.unicodeScalars
        if scalars.contains("\u{FE0E}") { return false }
        return scalars.contains(where: { $0.properties.isEmojiPresentation || $0.properties.isEmojiModifier })
            || (scalars.contains(where: \.properties.isEmoji)
                && scalars.contains(where: { $0 == "\u{FE0F}" || $0 == "\u{200D}" || $0 == "\u{20E3}" }))
    }

    func slices(run: CTRun, line: LYGlyphTextLayout.Line, paint: PressedTextDrawing.Run) -> [GlyphSlice] {
        guard paint.glyphCount > 0 else { return [] }
        let whole = GlyphSlice(
            paint: paint, range: CFRange(location: 0, length: paint.glyphCount),
            preservesColor: paint.isColorGlyph
        )
        guard !paint.isColorGlyph, !paint.isTruncationToken, !ranges.isEmpty else { return [whole] }
        let runRange = CTRunGetStringRange(run)
        guard runRange.location >= 0, runRange.length > 0 else { return [whole] }
        let localEnd = runRange.location + runRange.length
        let offset = line.sourceOffset(forLineLocation: runRange.location)
        let sourceRange = (runRange.location + offset) ..< (localEnd + offset)
        let matches = rangesForRun(sourceRange)
        guard !matches.isEmpty else { return [whole] }

        var indices = Array(repeating: CFIndex(kCFNotFound), count: paint.glyphCount)
        CTRunGetStringIndices(run, CFRange(location: 0, length: paint.glyphCount), &indices)
        guard indices.allSatisfy({ $0 >= runRange.location && $0 < localEnd }) else { return [whole] }
        // 排序只用于查找 shaping group 的结束位置，输出仍按原始 glyph 序号绘制。
        let starts = Set(indices).sorted()
        var colorStarts = Set<Int>()
        var match = matches.startIndex
        for (index, start) in starts.enumerated() {
            let end = index + 1 < starts.count ? starts[index + 1] : localEnd
            while match < matches.endIndex, matches[match].upperBound <= start + offset {
                match += 1
            }
            if match < matches.endIndex, matches[match].lowerBound < end + offset {
                colorStarts.insert(start)
            }
        }

        var slices: [GlyphSlice] = []
        var start = 0
        while start < indices.count {
            let color = colorStarts.contains(indices[start])
            var end = start + 1
            while end < indices.count, colorStarts.contains(indices[end]) == color {
                end += 1
            }
            slices.append(.init(
                paint: paint, range: CFRange(location: start, length: end - start), preservesColor: color
            ))
            start = end
        }
        return slices
    }

    private func rangesForRun(_ run: Range<Int>) -> ArraySlice<Range<Int>> {
        var lower = 0
        var upper = ranges.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if ranges[middle].upperBound <= run.lowerBound { lower = middle + 1 } else { upper = middle }
        }
        var end = lower
        while end < ranges.count, ranges[end].lowerBound < run.upperBound {
            end += 1
        }
        return ranges[lower ..< end]
    }
}

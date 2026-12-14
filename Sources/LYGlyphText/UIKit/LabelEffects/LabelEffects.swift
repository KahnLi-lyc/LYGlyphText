import UIKit

@MainActor
final class LabelEffects: NSObject {
    let content = CALayer()
    let replicator = CAReplicatorLayer()
    let gradientLayer = CAGradientLayer()
    private let viewport = CALayer()
    private let glyphLayer = CALayer()
    private let colorLayer = CALayer()
    private let edgeMask = CAGradientLayer()
    private weak var owner: UILabel?
    private var requested = true
    private var sceneIsDeactivating = false
    private var input: Input?
    private var rasterKey: RasterKey?
    private var resolved: ResolvedText?
    private var appliedGradient: Gradient?
    private var appliedScroll: Scroll?
    private(set) var rasterBuildCount = 0
    private(set) var isRendering = false

    private struct Input: Equatable {
        let text: NSAttributedString
        let environment: LayoutEnvironment
        let wrapping: LYGlyphTextConfiguration.Wrapping
    }

    private struct RasterKey: Equatable {
        let size: CGSize
        let scale: CGFloat
        let lineLimit: Int
        let truncation: LYGlyphTextConfiguration.TruncationMode
        let scrolling: Bool
        let gradient: Bool
    }

    private struct Gradient: Equatable {
        let colors: [CGColor]
        let locations: [NSNumber]?
        let start: CGPoint
        let end: CGPoint
        let duration: TimeInterval?
    }

    private struct Scroll: Equatable {
        let distance: CGFloat
        let speed: CGFloat
        let originX: CGFloat
    }

    override init() {
        super.init()
        viewport.masksToBounds = true
        viewport.addSublayer(replicator)
        replicator.addSublayer(content)
        content.addSublayer(gradientLayer)
        content.addSublayer(colorLayer)
        edgeMask.colors = [UIColor.clear.cgColor, UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
        edgeMask.startPoint = CGPoint(x: 0, y: 0.5)
        edgeMask.endPoint = CGPoint(x: 1, y: 0.5)
    }

    func move(to label: UILabel) {
        owner = label
        sceneIsDeactivating = false
        let center = NotificationCenter.default
        center.removeObserver(self)
        if let scene = label.window?.windowScene {
            center.addObserver(
                self,
                selector: #selector(sceneStopping),
                name: UIScene.willDeactivateNotification,
                object: scene
            )
            center.addObserver(
                self,
                selector: #selector(sceneActivated),
                name: UIScene.didActivateNotification,
                object: scene
            )
        }
        if label.window != nil {
            center.addObserver(
                self, selector: #selector(environmentChanged),
                name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil
            )
        }
        if label.window == nil { stopAnimations() }
        label.setNeedsLayout()
    }

    @objc private func sceneStopping() {
        sceneIsDeactivating = true
        stopAnimations()
        owner?.setNeedsLayout()
    }

    @objc private func sceneActivated() {
        sceneIsDeactivating = false
        environmentChanged()
    }

    @objc private func environmentChanged() {
        owner?.setNeedsLayout()
    }

    func mayAnimate(_ label: UILabel, respectsReduceMotion: Bool) -> Bool {
        requested && !sceneIsDeactivating && label.window != nil && !label.isHidden &&
            (label.window?.windowScene?.activationState ?? .foregroundActive) == .foregroundActive &&
            Self.allowsSystemMotion(
                respectsReduceMotion: respectsReduceMotion,
                systemReduceMotion: UIAccessibility.isReduceMotionEnabled
            )
    }

    static func allowsSystemMotion(respectsReduceMotion: Bool, systemReduceMotion: Bool) -> Bool {
        !respectsReduceMotion || !systemReduceMotion
    }

    func pause(_ label: UILabel) {
        requested = false
        stopAnimations()
        label.setNeedsLayout()
    }

    func resume(_ label: UILabel) {
        requested = true
        label.setNeedsLayout()
    }

    func reset(_ label: UILabel) {
        requested = true
        stopAnimations()
        stopRendering(label, discard: true)
        label.text = nil
        label.attributedText = nil
    }

    private func stopAnimations() {
        gradientLayer.removeAnimation(forKey: "colors")
        content.removeAnimation(forKey: "position.x")
        appliedGradient = nil
        appliedScroll = nil
    }

    private func stopRendering(_ label: UILabel, discard: Bool = false) {
        if isRendering {
            isRendering = false
            viewport.removeFromSuperlayer()
            stopAnimations()
            label.setNeedsDisplay()
        }
        replicator.instanceCount = 1
        if discard {
            input = nil
            resolved = nil
            rasterKey = nil
            glyphLayer.contents = nil
            colorLayer.contents = nil
            gradientLayer.colors = nil
            gradientLayer.locations = nil
            gradientLayer.mask = nil
            viewport.mask = nil
        }
    }

    func update(
        label: UILabel, gradient style: LYGlyphTextGradientStyle?, marquee: LYGlyphTextMarqueeConfiguration?,
        allowsMotion: Bool
    ) {
        let gradient = style.flatMap { $0.colors.isEmpty ? nil : $0 }
        let scrolling = label.numberOfLines == 1 && allowsMotion ? marquee : nil
        let scale = max(1, label.traitCollection.displayScale)
        let bounds = label.bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard gradient != nil || scrolling != nil, bounds.width > 0, bounds.height > 0,
              !label.adjustsFontSizeToFitWidth,
              label.attributedText?.length ?? label.text?.utf16.count ?? 0 > 0
        else {
            stopRendering(label)
            return
        }

        // UILabel 的单行固有尺寸包含其属性文字及字距，并在像素边界与视口比较。
        let width = scrolling.map { _ in
            LayoutNumber.pixelCeil(label.intrinsicContentSize.width, scale: scale)
        } ?? 0
        let activeScroll = width > LayoutNumber.pixelCeil(bounds.width, scale: scale) ? scrolling : nil
        guard activeScroll != nil || gradient != nil else {
            stopRendering(label)
            return
        }
        let size = CGSize(width: activeScroll == nil ? bounds.width : width + 1 / scale, height: bounds.height)
        let pixelWidth = size.width * scale
        let pixelHeight = size.height * scale
        guard pixelWidth <= 8192, pixelHeight <= 8192, pixelWidth * pixelHeight <= 16_777_216 else {
            stopRendering(label)
            return
        }
        let text = LabelTextRaster.attributedText(for: label, gradient: gradient != nil, scrolling: activeScroll != nil)
        let wrapping: LYGlyphTextConfiguration.Wrapping = label.lineBreakMode == .byCharWrapping ? .character : .word
        let newInput = Input(text: text, environment: LayoutEnvironment(label.traitCollection), wrapping: wrapping)
        if input != newInput {
            guard let document = try? LYGlyphTextDocument(attributedText: text) else {
                stopRendering(label, discard: true)
                return
            }
            resolved = ResolvedText(document: document, traits: label.traitCollection, wrapping: wrapping)
            input = newInput
            rasterKey = nil
        }
        guard let resolved else { return }

        let truncation: LYGlyphTextConfiguration.TruncationMode = switch label.lineBreakMode {
        case .byTruncatingHead: .head
        case .byTruncatingMiddle: .middle
        default: .tail
        }
        let key = RasterKey(
            size: size, scale: scale, lineLimit: label.numberOfLines, truncation: truncation,
            scrolling: activeScroll != nil, gradient: gradient != nil
        )
        if key != rasterKey {
            let layout = resolved.layout(
                width: size.width, insets: .zero, scale: scale,
                numberOfLines: activeScroll == nil ? label.numberOfLines : 1, truncationMode: truncation,
                displayData: gradient == nil
            )
            let raster = LabelTextRaster(layout: layout, size: size, scale: scale, gradient: gradient != nil)
            glyphLayer.contents = gradient != nil ? raster.glyphs : nil
            glyphLayer.contentsScale = scale
            colorLayer.contents = gradient != nil ? raster.colorGlyphs : raster.glyphs
            colorLayer.contentsScale = scale
            rasterBuildCount += 1
            rasterKey = key
        }
        if !isRendering {
            isRendering = true
            label.layer.addSublayer(viewport)
            label.setNeedsDisplay()
        }

        viewport.frame = bounds
        replicator.frame = viewport.bounds
        let rtl = label.effectiveUserInterfaceLayoutDirection == .rightToLeft
        let x = activeScroll != nil && rtl ? bounds.width - size.width : 0
        content.frame = CGRect(origin: CGPoint(x: x, y: 0), size: size)
        gradientLayer.frame = content.bounds
        glyphLayer.frame = content.bounds
        colorLayer.frame = content.bounds
        gradientLayer.mask = gradient != nil ? glyphLayer : nil
        gradientLayer.isHidden = gradient == nil
        updateGradient(gradient, traits: label.traitCollection, allowsMotion: allowsMotion)
        updateScroll(activeScroll, rtl: rtl, x: content.position.x, size: size)
    }

    private func updateGradient(
        _ style: LYGlyphTextGradientStyle?, traits: UITraitCollection, allowsMotion: Bool
    ) {
        let gradient = style.map { style in
            let colors = style.colors.map { $0.resolvedColor(with: traits).cgColor }
            var duration: TimeInterval?
            if case let .flowing(seconds) = style.motion, allowsMotion, colors.count > 1 {
                duration = seconds
            }
            return Gradient(
                colors: colors.count == 1 ? colors + colors : colors,
                locations: colors.count > 1 ? style.locations?.map { NSNumber(value: Double($0)) } : nil,
                start: style.startPoint, end: style.endPoint, duration: duration
            )
        }
        guard appliedGradient != gradient else { return }
        appliedGradient = gradient
        gradientLayer.removeAnimation(forKey: "colors")
        guard let gradient else { return }
        gradientLayer.colors = gradient.colors
        gradientLayer.locations = gradient.locations
        gradientLayer.startPoint = gradient.start
        gradientLayer.endPoint = gradient.end
        guard let duration = gradient.duration else { return }
        let animation = CAKeyframeAnimation(keyPath: "colors")
        var colors = gradient.colors
        var frames = [colors]
        for _ in gradient.colors {
            colors = Array(colors.dropFirst()) + Array(colors.prefix(1))
            frames.append(colors)
        }
        animation.values = frames
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        animation.repeatCount = .infinity
        gradientLayer.add(animation, forKey: "colors")
    }

    private func updateScroll(
        _ configuration: LYGlyphTextMarqueeConfiguration?, rtl: Bool, x: CGFloat, size: CGSize
    ) {
        guard let configuration else {
            viewport.mask = nil
            replicator.instanceCount = 1
            content.removeAnimation(forKey: "position.x")
            appliedScroll = nil
            return
        }
        let distance = (size.width + configuration.repeatSpacing) * (rtl ? -1 : 1)
        let duration = abs(distance) / configuration.pointsPerSecond
        guard duration.isFinite, duration > 0 else {
            replicator.instanceCount = 1
            viewport.mask = nil
            content.removeAnimation(forKey: "position.x")
            appliedScroll = nil
            return
        }
        replicator.instanceCount = 2
        replicator.instanceTransform = CATransform3DMakeTranslation(distance, 0, 0)
        let fraction = min(0.5, configuration.fadeLength / viewport.bounds.width)
        edgeMask.frame = viewport.bounds
        edgeMask.locations = [0, NSNumber(value: Double(fraction)), NSNumber(value: Double(1 - fraction)), 1]
        viewport.mask = fraction > 0 ? edgeMask : nil

        let scroll = Scroll(distance: distance, speed: configuration.pointsPerSecond, originX: x)
        guard appliedScroll != scroll else { return }
        appliedScroll = scroll
        let animation = CABasicAnimation(keyPath: "position.x")
        animation.fromValue = x
        animation.toValue = x - distance
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        animation.repeatCount = .infinity
        content.add(animation, forKey: "position.x")
    }
}

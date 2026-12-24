import UIKit

@MainActor
final class LabelEffects: NSObject {
    let content = CALayer()
    let replicator = CAReplicatorLayer()
    let gradientLayer = CAGradientLayer()
    private let viewport = CALayer()
    private let glyphLayer = CALayer()
    private let colorLayer = CALayer()
    private let decorationLayer = CALayer()
    private let edgeMask = CAGradientLayer()
    private weak var owner: UILabel?
    private var requested = true
    private var sceneIsDeactivating = false
    private var input: Input?
    private var rasterKey: RasterKey?
    private var resolved: ResolvedText?
    private var measuredWidth: (key: WidthKey, value: CGFloat)?
    private var palette: (colors: [UIColor], traits: UITraitCollection, resolved: [CGColor])?
    private var geometry: Geometry?
    private var scrollGeometry: ScrollGeometry?
    private var gradientRequest: GradientRequest?
    private var appliedGradient: Gradient?
    private var appliedScroll: Scroll?
    private var revision: UInt64 = 0
    private var source = ""
    private var hasDecorations = false
    private var usesSystemDrawing = false
    private(set) var inputBuildCount = 0
    private(set) var rasterBuildCount = 0
    private(set) var widthMeasurementCount = 0
    private(set) var paletteResolutionCount = 0
    private(set) var layerUpdateCount = 0
    private(set) var animationInstallCount = 0
    private(set) var isRendering = false

    enum MotionState {
        case running
        case paused
        case disabled
    }

    private struct Input: Equatable {
        let revision: UInt64
        let environment: LayoutEnvironment
        let wrapping: LYGlyphTextConfiguration.Wrapping
        let direction: UIUserInterfaceLayoutDirection
        let scrolling: Bool
    }

    private struct RasterKey: Equatable {
        let size: CGSize
        let scale: CGFloat
        let lineLimit: Int
        let truncation: LYGlyphTextConfiguration.TruncationMode
        let scrolling: Bool
        let gradient: Bool
        let alignment: LabelTextRaster.VerticalAlignment
        let nativeTruncation: Bool
    }

    private struct WidthKey: Equatable {
        let revision: UInt64
        let environment: LayoutEnvironment
        let direction: UIUserInterfaceLayoutDirection
        let font: UIFont?
        let lineBreak: NSLineBreakMode
        let preferredWidth: CGFloat
    }

    private struct Geometry: Equatable {
        let viewport: CGRect
        let content: CGRect
        let gradient: Bool
    }

    private struct ScrollGeometry: Equatable {
        let distance: CGFloat
        let fadeBounds: CGRect
        let fraction: CGFloat
    }

    private struct GradientRequest: Equatable {
        let style: LYGlyphTextGradientStyle?
        let traits: UITraitCollection
        let motionSize: CGSize?
    }

    private struct Gradient: Equatable {
        let colors: [CGColor]
        let locations: [NSNumber]?
        let start: CGPoint
        let end: CGPoint
        let motion: GradientMotion?
    }

    private struct GradientMotion: Equatable {
        let duration: TimeInterval
        let coverage: Range<Int>
    }

    private struct Scroll: Equatable {
        let distance: CGFloat
        let speed: CGFloat
        let originX: CGFloat
        let repeatDelay: TimeInterval
    }

    override init() {
        super.init()
        viewport.masksToBounds = true
        viewport.addSublayer(replicator)
        replicator.addSublayer(content)
        content.addSublayer(decorationLayer)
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
        if label.window == nil { setPaused(true) }
        label.setNeedsLayout()
    }

    @objc private func sceneStopping() {
        sceneIsDeactivating = true
        setPaused(true)
        owner?.setNeedsLayout()
    }

    @objc private func sceneActivated() {
        sceneIsDeactivating = false
        environmentChanged()
    }

    @objc private func environmentChanged() {
        owner?.setNeedsLayout()
    }

    func invalidateText(_ label: UILabel) {
        revision &+= 1
        label.setNeedsLayout()
    }

    func invalidateIntrinsicWidth() {
        measuredWidth = nil
    }

    func visibilityChanged(_ label: UILabel) {
        if label.isHidden { setPaused(true) }
        label.setNeedsLayout()
    }

    func motionState(for label: UILabel, respectsReduceMotion: Bool) -> MotionState {
        guard Self.allowsSystemMotion(
            respectsReduceMotion: respectsReduceMotion, systemReduceMotion: UIAccessibility.isReduceMotionEnabled
        ) else { return .disabled }
        guard requested, !sceneIsDeactivating, label.window != nil, !label.isHidden,
              (label.window?.windowScene?.activationState ?? .foregroundActive) == .foregroundActive
        else { return .paused }
        return .running
    }

    static func allowsSystemMotion(respectsReduceMotion: Bool, systemReduceMotion: Bool) -> Bool {
        !respectsReduceMotion || !systemReduceMotion
    }

    func pause(_ label: UILabel) {
        requested = false
        setPaused(true)
        label.setNeedsLayout()
    }

    func resume(_ label: UILabel) {
        requested = true
        label.setNeedsLayout()
    }

    private func setPaused(_ paused: Bool) {
        if paused, content.speed != 0 {
            // 两个动效共享 content 的本地时钟。将父层的时间转换为 content 的时间后冻结。
            let localTime = content.convertTime(CACurrentMediaTime(), from: nil)
            content.speed = 0
            content.timeOffset = localTime
        } else if !paused, content.speed == 0 {
            let pausedTime = content.timeOffset
            content.speed = 1
            content.timeOffset = 0
            content.beginTime = 0
            content.beginTime = content.convertTime(CACurrentMediaTime(), from: nil) - pausedTime
        }
    }

    func reset(_ label: UILabel) {
        requested = true
        stopRendering(label, discard: true)
        label.text = nil
        label.attributedText = nil
    }

    private func stopAnimations() {
        gradientLayer.removeAnimation(forKey: GradientAnimation.key)
        content.removeAnimation(forKey: "position.x")
        content.speed = 1
        content.timeOffset = 0
        content.beginTime = 0
        gradientRequest = nil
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
        applyScrollGeometry(nil)
        if discard {
            measuredWidth = nil
            palette = nil
            geometry = nil
            input = nil
            resolved = nil
            rasterKey = nil
            glyphLayer.contents = nil
            colorLayer.contents = nil
            decorationLayer.contents = nil
            gradientLayer.colors = nil
            gradientLayer.locations = nil
            gradientLayer.mask = nil
            viewport.mask = nil
        }
    }

    func update(
        label: UILabel, gradient style: LYGlyphTextGradientStyle?, marquee: LYGlyphTextMarqueeConfiguration?,
        motion: MotionState
    ) {
        let gradient = style.flatMap(\.renderable)
        let keepsScroll = motion == .paused && appliedScroll != nil
        let scrolling = label.numberOfLines == 1 && (motion == .running || keepsScroll) ? marquee : nil
        let traits = label.traitCollection
        let scale = max(1, traits.displayScale)
        let bounds = label.bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard gradient != nil || scrolling != nil, bounds.width > 0, bounds.height > 0,
              !label.adjustsFontSizeToFitWidth,
              !(label.minimumScaleFactor > 0 && label.numberOfLines == 1),
              label.attributedText.map({ $0.length > 0 }) ?? !(label.text?.isEmpty ?? true)
        else {
            stopRendering(label)
            return
        }

        // UILabel 的单行固有尺寸包含其属性文字及字距，并在像素边界与视口比较。
        let direction = label.effectiveUserInterfaceLayoutDirection
        let environment = LayoutEnvironment(traits)
        let width = scrolling.map { _ in
            let key = WidthKey(
                revision: revision, environment: environment, direction: direction,
                font: label.font, lineBreak: label.lineBreakMode, preferredWidth: label.preferredMaxLayoutWidth
            )
            if let measuredWidth, measuredWidth.key == key { return measuredWidth.value }
            let value = LayoutNumber.pixelCeil(label.intrinsicContentSize.width, scale: scale)
            measuredWidth = (key, value)
            widthMeasurementCount += 1
            return value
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
        let wrapping: LYGlyphTextConfiguration.Wrapping = label.lineBreakMode == .byCharWrapping ? .character : .word
        let newInput = Input(
            revision: revision, environment: environment, wrapping: wrapping,
            direction: direction, scrolling: activeScroll != nil
        )
        if input != newInput {
            let text = LabelTextRaster.attributedText(for: label, scrolling: activeScroll != nil)
            guard let document = try? LYGlyphTextDocument(attributedText: text) else {
                stopRendering(label, discard: true)
                return
            }
            source = document.string
            hasDecorations = document.styleRuns.contains {
                $0.background != nil || $0.backgroundStyle != nil || $0.underlineStyle != 0 || $0
                    .strikethroughStyle != 0
            }
            resolved = ResolvedText(document: document, traits: traits, wrapping: wrapping)
            input = newInput
            inputBuildCount += 1
            rasterKey = nil
        }
        guard let resolved else { return }

        let truncation: LYGlyphTextConfiguration.TruncationMode = switch label.lineBreakMode {
        case .byTruncatingHead: .head
        case .byTruncatingMiddle: .middle
        default: .tail
        }
        let handlesTruncation = switch label.lineBreakMode {
        case .byTruncatingHead, .byTruncatingMiddle, .byTruncatingTail: true
        default: false
        }
        let nativeTruncation = activeScroll == nil && (
            label.lineBreakMode == .byClipping ||
                (handlesTruncation && label.allowsDefaultTighteningForTruncation)
        )
        let key = RasterKey(
            size: size, scale: scale, lineLimit: label.numberOfLines, truncation: truncation,
            scrolling: activeScroll != nil, gradient: gradient != nil,
            alignment: .init(label.contentMode), nativeTruncation: nativeTruncation
        )
        if key != rasterKey {
            let layout = resolved.layout(
                width: size.width, insets: .zero, scale: scale,
                numberOfLines: activeScroll == nil ? label.numberOfLines : 1, truncationMode: truncation,
                displayData: gradient == nil || hasDecorations
            )
            rasterKey = key
            usesSystemDrawing = nativeTruncation && layout.didTruncate
            if !usesSystemDrawing {
                let raster = LabelTextRaster(
                    layout: layout, source: source, size: size, scale: scale,
                    gradient: gradient != nil, alignment: key.alignment
                )
                glyphLayer.contents = gradient != nil ? raster.glyphs : nil
                glyphLayer.contentsScale = scale
                colorLayer.contents = gradient != nil ? raster.colorGlyphs : raster.glyphs
                colorLayer.contentsScale = scale
                colorLayer.frame = gradient != nil ? raster.colorSurface?.frame ?? .zero : CGRect(
                    origin: .zero,
                    size: size
                )
                decorationLayer.contents = raster.decorations
                decorationLayer.contentsScale = scale
                decorationLayer.frame = raster.decorationSurface?.frame ?? .zero
                layerUpdateCount += 1
                rasterBuildCount += 1
            }
        }
        guard !usesSystemDrawing else {
            stopRendering(label)
            return
        }
        if !isRendering {
            isRendering = true
            label.layer.addSublayer(viewport)
            label.setNeedsDisplay()
        }

        let rtl = direction == .rightToLeft
        let x = activeScroll != nil && rtl ? bounds.width - size.width : 0
        let nextGeometry = Geometry(
            viewport: bounds, content: CGRect(x: x, y: 0, width: size.width, height: size.height),
            gradient: gradient != nil
        )
        if nextGeometry != geometry {
            geometry = nextGeometry
            viewport.frame = bounds
            replicator.frame = viewport.bounds
            content.frame = nextGeometry.content
            gradientLayer.frame = content.bounds
            glyphLayer.frame = content.bounds
            gradientLayer.mask = gradient != nil ? glyphLayer : nil
            gradientLayer.isHidden = gradient == nil
            layerUpdateCount += 1
        }
        setPaused(motion == .paused)
        let keepsGradient = motion == .paused && appliedGradient?.motion != nil
        updateGradient(gradient, traits: traits, animates: motion == .running || keepsGradient)
        updateScroll(activeScroll, rtl: rtl, x: content.position.x, size: size)
    }

    private func updateGradient(
        _ style: LYGlyphTextGradientStyle?, traits: UITraitCollection, animates: Bool
    ) {
        let motionSize: CGSize? = if case .flowing = style?.motion, animates { content.bounds.size } else { nil }
        let request = GradientRequest(style: style, traits: traits, motionSize: motionSize)
        // 离屏期间动画可能已被移除。仅在允许播放时修复缺失的时间线，保留另一条动画的进度。
        let needsAnimation = content.speed != 0 && appliedGradient?.motion != nil &&
            gradientLayer.animation(forKey: GradientAnimation.key) == nil
        guard request != gradientRequest || needsAnimation else { return }
        gradientRequest = request
        let gradient = style.map { style in
            if palette?.colors != style.colors || palette?.traits != traits {
                palette = (style.colors, traits, style.colors.map { $0.resolvedColor(with: traits).cgColor })
                paletteResolutionCount += 1
            }
            let colors = palette?.resolved ?? []
            var motion: GradientMotion?
            if case let .flowing(seconds) = style.motion, let motionSize, colors.count > 1,
               let coverage = GradientAnimation.coverage(
                   start: style.startPoint,
                   end: style.endPoint,
                   size: motionSize
               )
            {
                motion = GradientMotion(duration: seconds, coverage: coverage)
            }
            return Gradient(
                colors: colors.count == 1 ? colors + colors : colors,
                locations: colors.count > 1 ? style.locations?.map { NSNumber(value: Double($0)) } : nil,
                start: style.startPoint, end: style.endPoint, motion: motion
            )
        }
        guard appliedGradient != gradient || needsAnimation else { return }
        appliedGradient = gradient
        gradientLayer.removeAnimation(forKey: GradientAnimation.key)
        layerUpdateCount += 1
        guard let gradient else {
            palette = nil
            gradientLayer.colors = nil
            gradientLayer.locations = nil
            return
        }
        gradientLayer.colors = gradient.colors
        gradientLayer.locations = gradient.locations
        gradientLayer.startPoint = gradient.start
        gradientLayer.endPoint = gradient.end
        if let motion = gradient.motion {
            animationInstallCount += 1
            GradientAnimation.apply(
                to: gradientLayer, colors: gradient.colors, locations: gradient.locations,
                start: gradient.start, end: gradient.end, duration: motion.duration, coverage: motion.coverage
            )
        }
    }

    private func updateScroll(
        _ configuration: LYGlyphTextMarqueeConfiguration?, rtl: Bool, x: CGFloat, size: CGSize
    ) {
        guard let configuration else {
            stopScroll()
            return
        }
        let distance = (size.width + configuration.repeatSpacing) * (rtl ? -1 : 1)
        let travel = TimeInterval(abs(distance) / configuration.pointsPerSecond)
        let delay = configuration.repeatDelay
        let duration = travel + delay
        guard duration.isFinite, travel > 0 else {
            stopScroll()
            return
        }
        let fraction = min(0.5, configuration.fadeLength / viewport.bounds.width)
        applyScrollGeometry(.init(distance: distance, fadeBounds: viewport.bounds, fraction: fraction))

        let scroll = Scroll(distance: distance, speed: configuration.pointsPerSecond, originX: x, repeatDelay: delay)
        guard appliedScroll != scroll || (content.speed != 0 && content.animation(forKey: "position.x") == nil)
        else { return }
        appliedScroll = scroll
        let animation: CAPropertyAnimation
        if delay > 0 {
            // 把停留放进每轮位移动画，避免暂停渐变共用的图层时钟。
            let keyframes = CAKeyframeAnimation(keyPath: "position.x")
            keyframes.values = [x, x, x - distance]
            keyframes.keyTimes = [0, NSNumber(value: delay / duration), 1]
            keyframes.calculationMode = .linear
            animation = keyframes
        } else {
            let continuous = CABasicAnimation(keyPath: "position.x")
            continuous.fromValue = x
            continuous.toValue = x - distance
            animation = continuous
        }
        animation.duration = duration
        animation.beginTime = content.convertTime(CACurrentMediaTime(), from: nil)
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        animation.repeatCount = .infinity
        content.add(animation, forKey: "position.x")
        animationInstallCount += 1
    }

    private func stopScroll() {
        applyScrollGeometry(nil)
        guard appliedScroll != nil else { return }
        content.removeAnimation(forKey: "position.x")
        appliedScroll = nil
    }

    private func applyScrollGeometry(_ geometry: ScrollGeometry?) {
        guard geometry != scrollGeometry else { return }
        scrollGeometry = geometry
        layerUpdateCount += 1
        guard let geometry else {
            replicator.instanceCount = 1
            viewport.mask = nil
            return
        }
        replicator.instanceCount = 2
        replicator.instanceTransform = CATransform3DMakeTranslation(geometry.distance, 0, 0)
        edgeMask.frame = geometry.fadeBounds
        edgeMask.locations = [
            0,
            NSNumber(value: Double(geometry.fraction)),
            NSNumber(value: Double(1 - geometry.fraction)),
            1
        ]
        viewport.mask = geometry.fraction > 0 ? edgeMask : nil
    }
}

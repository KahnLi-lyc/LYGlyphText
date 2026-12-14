import UIKit

/// 可独立配置文字渐变和单行连续滚动的 UIKit 文字标签。
public final class LYGlyphTextGradientMarqueeLabel: UILabel {
    let effects = LabelEffects()

    /// 渐变样式。nil 使用普通文字颜色。
    public var gradientStyle: LYGlyphTextGradientStyle? {
        didSet { if oldValue != gradientStyle { setNeedsLayout() } }
    }

    /// 单行滚动配置。nil 停止滚动并按静态标签显示。
    public var marqueeConfiguration: LYGlyphTextMarqueeConfiguration? = .init() {
        didSet { if oldValue != marqueeConfiguration { setNeedsLayout() } }
    }

    /// 为 true 时随系统「减弱动态效果」设置停播。默认 true。
    public var respectsReduceMotion = true {
        didSet { if oldValue != respectsReduceMotion { setNeedsLayout() } }
    }

    /// 创建单行标签，静态溢出时使用尾部截断。
    override public init(frame: CGRect) {
        super.init(frame: frame)
        numberOfLines = 1
        lineBreakMode = .byTruncatingTail
    }

    /// 从归档恢复标签。
    public required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    override public var accessibilityLabel: String? {
        get { super.accessibilityLabel ?? attributedText?.string ?? text }
        set { super.accessibilityLabel = newValue }
    }

    override public var text: String? {
        didSet { if oldValue != text { setNeedsLayout() } }
    }

    override public var attributedText: NSAttributedString? {
        didSet { if oldValue != attributedText { setNeedsLayout() } }
    }

    override public var font: UIFont! {
        didSet { if oldValue != font { setNeedsLayout() } }
    }

    override public var textColor: UIColor! {
        didSet { if oldValue != textColor { setNeedsLayout() } }
    }

    override public var textAlignment: NSTextAlignment {
        didSet { if oldValue != textAlignment { setNeedsLayout() } }
    }

    override public var numberOfLines: Int {
        didSet { if oldValue != numberOfLines { setNeedsLayout() } }
    }

    override public var lineBreakMode: NSLineBreakMode {
        didSet { if oldValue != lineBreakMode { setNeedsLayout() } }
    }

    override public var adjustsFontSizeToFitWidth: Bool {
        didSet { if oldValue != adjustsFontSizeToFitWidth { setNeedsLayout() } }
    }

    override public var isHidden: Bool {
        didSet { if oldValue != isHidden { setNeedsLayout() } }
    }

    override public var semanticContentAttribute: UISemanticContentAttribute {
        didSet { if oldValue != semanticContentAttribute { setNeedsLayout() } }
    }

    /// 暂停当前动效，保留展示样式。
    public func pauseMotion() {
        effects.pause(self)
    }

    /// 恢复当前样式允许的动效。
    public func resumeMotion() {
        effects.resume(self)
    }

    /// 清理内容、自定义样式和动效，以便列表复用。
    public func prepareForReuse() {
        effects.reset(self)
        gradientStyle = nil
        marqueeConfiguration = .init()
        respectsReduceMotion = true
    }

    override public func didMoveToWindow() {
        super.didMoveToWindow()
        effects.move(to: self)
    }

    override public func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        setNeedsLayout()
    }

    override public func layoutSubviews() {
        super.layoutSubviews()
        effects.update(
            label: self, gradient: gradientStyle, marquee: marqueeConfiguration,
            allowsMotion: effects.mayAnimate(self, respectsReduceMotion: respectsReduceMotion)
        )
    }

    override public func drawText(in rect: CGRect) {
        if !effects.isRendering { super.drawText(in: rect) }
    }
}

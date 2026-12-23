import UIKit

/// 单行文字溢出时的循环滚动配置。
public struct LYGlyphTextMarqueeConfiguration: Equatable, Sendable {
    /// 每秒移动的 point。
    public let pointsPerSecond: CGFloat
    /// 循环中相邻两份文字之间的距离，单位为 point。
    public let repeatSpacing: CGFloat
    /// 视口两端的渐隐长度，单位为 point。0 关闭渐隐。
    public let fadeLength: CGFloat
    /// 每轮（含首轮）滚动前在阅读起点停留的秒数，默认 0 表示连续滚动。停留不影响渐变动画。
    public let repeatDelay: TimeInterval

    /// 创建滚动配置。无效值使用各参数的默认值。
    public init(
        pointsPerSecond: CGFloat = 30,
        repeatSpacing: CGFloat = 16,
        fadeLength: CGFloat = 8,
        repeatDelay: TimeInterval = 0
    ) {
        self.pointsPerSecond = pointsPerSecond.isFinite && pointsPerSecond > 0 ? pointsPerSecond : 30
        self.repeatSpacing = repeatSpacing.isFinite && repeatSpacing >= 0 ? repeatSpacing : 16
        self.fadeLength = fadeLength.isFinite && fadeLength >= 0 ? fadeLength : 8
        self.repeatDelay = repeatDelay.isFinite && repeatDelay >= 0 ? repeatDelay : 0
    }
}

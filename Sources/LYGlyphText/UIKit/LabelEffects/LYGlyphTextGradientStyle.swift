import UIKit

/// 文字渐变的配色、方向和颜色动画。
public struct LYGlyphTextGradientStyle: Equatable {
    /// 渐变色在文字内的变化方式。
    public enum Motion: Equatable {
        /// 显示固定色板。
        case `static`
        /// 沿渐变轴连续移动色板，周期单位为秒。
        case flowing(duration: TimeInterval)
    }

    /// 渐变色。单个颜色用于纯色着色，空数组关闭渐变。
    public let colors: [UIColor]
    /// 归一化色标位置。nil 表示等距分布。
    public let locations: [CGFloat]?
    /// 渐变的归一化起点。
    public let startPoint: CGPoint
    /// 渐变的归一化终点。
    public let endPoint: CGPoint
    /// 颜色动画方式，默认为静态。
    public let motion: Motion

    var renderable: Self? {
        colors.isEmpty ? nil : self
    }

    /// 创建文字渐变。无效的色标按等距分布处理，非正或非有限的周期按静态处理。
    public init(
        colors: [UIColor], locations: [CGFloat]? = nil,
        startPoint: CGPoint = CGPoint(x: 0, y: 0.5), endPoint: CGPoint = CGPoint(x: 1, y: 0.5),
        motion: Motion = .static
    ) {
        self.colors = colors
        if colors.count > 1, let locations, locations.count == colors.count,
           locations.allSatisfy({ (0 ... 1).contains($0) }),
           zip(locations, locations.dropFirst()).allSatisfy({ $0 <= $1 })
        {
            self.locations = locations
        } else {
            self.locations = nil
        }
        self.startPoint = startPoint.x.isFinite && startPoint.y.isFinite ? startPoint : CGPoint(x: 0, y: 0.5)
        self.endPoint = endPoint.x.isFinite && endPoint.y.isFinite ? endPoint : CGPoint(x: 1, y: 0.5)
        if colors.count < 2 {
            self.motion = .static
        } else if case let .flowing(duration) = motion, !duration.isFinite || duration <= 0 {
            self.motion = .static
        } else {
            self.motion = motion
        }
    }
}

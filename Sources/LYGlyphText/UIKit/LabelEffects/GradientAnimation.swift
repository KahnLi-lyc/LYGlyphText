import UIKit

/// 在渐变轴上平移一个完整周期。镜像色板在交界处共享端点颜色。
@MainActor
enum GradientAnimation {
    static let key = "gradientPhase"

    /// 覆盖所有可见像素在渐变轴上的投影，以及动画平移的两个色板区间。
    static func coverage(start: CGPoint, end: CGPoint, size: CGSize) -> Range<Int>? {
        let x = (end.x - start.x) * size.width
        let y = (end.y - start.y) * size.height
        let lengthSquared = x * x + y * y
        guard lengthSquared.isFinite, lengthSquared > 0 else { return nil }
        let left = -start.x * size.width * x / lengthSquared
        let right = (1 - start.x) * size.width * x / lengthSquared
        let top = -start.y * size.height * y / lengthSquared
        let bottom = (1 - start.y) * size.height * y / lengthSquared
        let lower = floor(min(left, right) + min(top, bottom)) - 2
        let upper = ceil(max(left, right) + max(top, bottom))
        // 极短或远离标签的色轴使用静态配色，避免创建不受限的色标数组。
        guard lower >= -64, upper <= 64, upper > lower else { return nil }
        return Int(lower) ..< Int(upper)
    }

    static func apply(
        to layer: CAGradientLayer, colors: [CGColor], locations: [NSNumber]?,
        start: CGPoint, end: CGPoint, duration: TimeInterval, coverage: Range<Int>
    ) {
        let axis = CGPoint(x: end.x - start.x, y: end.y - start.y)
        guard let first = colors.first, let last = colors.last else { return }

        var stops = zip(colors, locations?.map(\.doubleValue) ?? colors.indices.map {
            Double($0) / Double(colors.count - 1)
        }).map { (color: $0, position: $1) }
        if let firstStop = stops.first, firstStop.position > 0 { stops.insert((first, 0), at: 0) }
        if let lastStop = stops.last, lastStop.position < 1 { stops.append((last, 1)) }

        let expanded = coverage.flatMap { interval in
            if interval.isMultiple(of: 2) {
                return stops.map { (color: $0.color, position: Double(interval) + $0.position) }
            }
            return stops.reversed().map { (color: $0.color, position: Double(interval + 1) - $0.position) }
        }
        let lower = Double(coverage.lowerBound)
        let span = Double(coverage.count)
        layer.colors = expanded.map(\.color)
        layer.locations = expanded.map { NSNumber(value: ($0.position - lower) / span) }

        func point(at position: CGFloat) -> CGPoint {
            CGPoint(x: start.x + position * axis.x, y: start.y + position * axis.y)
        }

        let upper = Double(coverage.upperBound)
        let endpoints = [("startPoint", lower, lower + 2), ("endPoint", upper, upper + 2)]
        let group = CAAnimationGroup()
        group.animations = endpoints.map { keyPath, from, to in
            let animation = CAKeyframeAnimation(keyPath: keyPath)
            animation.values = [NSValue(cgPoint: point(at: from)), NSValue(cgPoint: point(at: to))]
            animation.keyTimes = [0, 1]
            animation.calculationMode = .linear
            animation.duration = duration
            return animation
        }
        layer.startPoint = point(at: lower)
        layer.endPoint = point(at: upper)
        group.timingFunction = CAMediaTimingFunction(name: .linear)
        group.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil)
        group.duration = duration
        group.repeatCount = .infinity
        layer.add(group, forKey: key)
    }
}

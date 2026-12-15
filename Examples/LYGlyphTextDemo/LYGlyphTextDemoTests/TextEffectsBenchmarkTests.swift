@testable import LYGlyphText
@testable import LYGlyphTextDemo
import UIKit
import XCTest

@MainActor
final class TextEffectsBenchmarkTests: XCTestCase {
    struct Sample: Encodable {
        let workload: String
        let phase: String
        let nanoseconds: [UInt64]
        let p50: UInt64
        let p95: UInt64
        let inputBuilds: Int
        let rasterBuilds: Int
        let peakHeldBitmapBytes: Int
    }

    struct DisplayLinkSample: Encodable {
        let workload: String
        let intervals: [Double]
        let expectedIntervals: [Double]
        let lateCallbacks: Int
    }

    struct Report: Encodable {
        let steps: [Sample]
        let scrollingDisplayLink: [DisplayLinkSample]
    }

    func testEffectsList() async throws {
        #if DEBUG
            let iterations = 12
        #else
            let iterations = 120
        #endif
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let original = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        defer {
            window.isHidden = true
            window.rootViewController = nil
            original?.makeKey()
        }
        var output: [Sample] = []
        var displayLink: [DisplayLinkSample] = []
        for workload in Workload.allCases {
            let host = EffectsList(workload)
            window.rootViewController = host
            window.makeKeyAndVisible()
            host.view.layoutIfNeeded()
            let table = host.table
            XCTAssertGreaterThan(table.visibleCells.count, 0)

            output.append(sample(workload, "firstDisplay", count: iterations) { _ in
                let label = LYGlyphTextGradientMarqueeLabel(frame: CGRect(x: 0, y: 0, width: 320, height: 54))
                let elapsed = elapsedNanoseconds {
                    host.view.addSubview(label)
                    workload.bind(label)
                    label.layoutIfNeeded()
                    CATransaction.flush()
                }
                let result = (
                    elapsed,
                    label.effects.inputBuildCount,
                    label.effects.rasterBuildCount,
                    bitmapBytes(label.effects.content)
                )
                label.removeFromSuperview()
                return result
            })
            output.append(sample(workload, "stableLayout", count: iterations) { _ in
                step(host) {
                    for label in host.visibleLabels {
                        label.setNeedsLayout()
                        label.layoutIfNeeded()
                    }
                }
            })
            output.append(sample(workload, "scroll", count: iterations) { index in
                step(host) {
                    table.contentOffset.y = CGFloat(index + 1) * (2800.0 / 60)
                    table.layoutIfNeeded()
                }
            })
            #if !DEBUG
                table.contentOffset.y = 0
                table.layoutIfNeeded()
                await displayLink.append(ScrollDisplayLink.capture(table, workload: workload.rawValue, frames: 90))
            #endif
        }

        let demo = TextEffectsDemoController()
        window.rootViewController = demo
        demo.view.layoutIfNeeded()
        let table = try XCTUnwrap(descendants(of: demo.view).compactMap { $0 as? UITableView }.first)
        let controls = descendants(of: demo.view).compactMap { $0 as? UISegmentedControl }
        let palette = try XCTUnwrap(controls.first { $0.accessibilityIdentifier == "textEffectsPalette" })
        let motion = try XCTUnwrap(controls.first { $0.accessibilityIdentifier == "textEffectsMotion" })
        output.append(sample(.short, "demoPaletteAndMotion", count: iterations) { index in
            let labels = table.visibleCells.flatMap { descendants(of: $0) }.filter { !$0.isHidden }
            let effects = labels.compactMap {
                ($0 as? LYGlyphTextGradientLabel)?.effects ?? ($0 as? LYGlyphTextGradientMarqueeLabel)?.effects
            }
            let before = (effects.reduce(0) { $0 + $1.inputBuildCount }, effects.reduce(0) { $0 + $1.rasterBuildCount })
            let elapsed = elapsedNanoseconds {
                palette.selectedSegmentIndex = index % 3
                palette.sendActions(for: .valueChanged)
                motion.selectedSegmentIndex = index % 2
                motion.sendActions(for: .valueChanged)
                table.layoutIfNeeded()
                labels.forEach { $0.layoutIfNeeded() }
                CATransaction.flush()
            }
            return (
                elapsed, effects.reduce(0) { $0 + $1.inputBuildCount } - before.0,
                effects.reduce(0) { $0 + $1.rasterBuildCount } - before.1,
                effects.reduce(0) { $0 + bitmapBytes($1.content) }
            )
        })
        XCTAssertTrue(output.allSatisfy { $0.nanoseconds.count == iterations && $0.p95 > 0 })
        let data = try JSONEncoder().encode(Report(steps: output, scrollingDisplayLink: displayLink))
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
        attachment.name = "text-effects-benchmark.json"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func step(_ host: EffectsList, _ work: () -> Void) -> (UInt64, Int, Int, Int) {
        let before = host.counts
        let elapsed = elapsedNanoseconds {
            work()
            CATransaction.flush()
        }
        let after = host.counts
        return (
            elapsed,
            after.0 - before.0,
            after.1 - before.1,
            host.heldLabels.reduce(0) { $0 + bitmapBytes($1.effects.content) }
        )
    }

    private func elapsedNanoseconds(_ work: () -> Void) -> UInt64 {
        let start = DispatchTime.now().uptimeNanoseconds
        work()
        return DispatchTime.now().uptimeNanoseconds - start
    }

    private func sample(
        _ workload: Workload, _ phase: String, count: Int, _ run: (Int) -> (UInt64, Int, Int, Int)
    ) -> Sample {
        let values = (0 ..< count).map { index in autoreleasepool { run(index) } }
        let times = values.map(\.0)
        let sorted = times.sorted()
        return Sample(
            workload: workload.rawValue, phase: phase, nanoseconds: times,
            p50: sorted[(count + 1) / 2 - 1], p95: sorted[Int(ceil(Double(count) * 0.95)) - 1],
            inputBuilds: values.reduce(0) { $0 + $1.1 }, rasterBuilds: values.reduce(0) { $0 + $1.2 },
            peakHeldBitmapBytes: values.map(\.3).max() ?? 0
        )
    }

    private func descendants(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func bitmapBytes(_ root: CALayer) -> Int {
        var seen = Set<ObjectIdentifier>()
        func visit(_ layer: CALayer) -> Int {
            let own: Int
            if let contents = layer.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID,
               seen.insert(ObjectIdentifier(contents as AnyObject)).inserted
            {
                // swiftformat:disable:next noForceUnwrapInTests
                let image = contents as! CGImage
                own = image.bytesPerRow * image.height
            } else {
                own = 0
            }
            return own + (layer.mask.map(visit) ?? 0) + (layer.sublayers ?? []).reduce(0) { $0 + visit($1) }
        }
        return visit(root)
    }

    @MainActor
    private final class ScrollDisplayLink: NSObject {
        private let table: UITableView
        private let workload: String
        private let frames: Int
        private var previous: CFTimeInterval?
        private var intervals: [Double] = []
        private var expected: [Double] = []
        private var completion: CheckedContinuation<DisplayLinkSample, Never>?

        init(table: UITableView, workload: String, frames: Int) {
            self.table = table
            self.workload = workload
            self.frames = frames
        }

        static func capture(_ table: UITableView, workload: String, frames: Int) async -> DisplayLinkSample {
            let sampler = ScrollDisplayLink(table: table, workload: workload, frames: frames)
            return await withCheckedContinuation { completion in
                sampler.completion = completion
                let link = CADisplayLink(target: sampler, selector: #selector(tick(_:)))
                link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)
                link.add(to: .main, forMode: .common)
            }
        }

        @objc private func tick(_ link: CADisplayLink) {
            if let previous {
                let interval = link.timestamp - previous
                intervals.append(interval)
                expected.append(link.targetTimestamp - link.timestamp)
                table.contentOffset.y += 2800 * interval
                table.layoutIfNeeded()
            }
            previous = link.timestamp
            guard intervals.count == frames else { return }
            link.invalidate()
            completion?.resume(returning: DisplayLinkSample(
                workload: workload, intervals: intervals, expectedIntervals: expected,
                lateCallbacks: zip(intervals, expected).count { $0 > 1.5 * $1 }
            ))
            completion = nil
        }
    }

    private enum Workload: String, CaseIterable {
        case short, long, mixed

        func bind(_ label: LYGlyphTextGradientMarqueeLabel) {
            label.font = .systemFont(ofSize: 22)
            label.respectsReduceMotion = false
            label.gradientStyle = .init(colors: [.systemPink, .systemBlue], motion: .flowing(duration: 2))
            switch self {
            case .short: label.text = "Moonlight"
            case .long: label.text = String(repeating: "Midnight Studio · ", count: 8)
            case .mixed:
                let text = NSMutableAttributedString(string: "中英 Emoji 👨‍👩‍👧‍👦  ")
                text.append(NSAttributedString(string: "VIP", attributes: [
                    .backgroundColor: UIColor.systemYellow, .strikethroughStyle: NSUnderlineStyle.single.rawValue
                ]))
                label.attributedText = text
            }
        }
    }

    private final class EffectsList: UIViewController, UITableViewDataSource, UITableViewDelegate {
        let table = UITableView()
        let workload: Workload
        private let labels = NSHashTable<LYGlyphTextGradientMarqueeLabel>.weakObjects()

        var visibleLabels: [LYGlyphTextGradientMarqueeLabel] {
            table.visibleCells.compactMap { $0 as? EffectRow }.map(\.label)
        }

        var heldLabels: [LYGlyphTextGradientMarqueeLabel] {
            labels.allObjects
        }

        var counts: (Int, Int) {
            heldLabels.reduce((0, 0)) { ($0.0 + $1.effects.inputBuildCount, $0.1 + $1.effects.rasterBuildCount) }
        }

        init(_ workload: Workload) {
            self.workload = workload
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            nil
        }

        override func loadView() {
            view = table
            table.rowHeight = 54
            table.dataSource = self
            table.delegate = self
            table.register(EffectRow.self, forCellReuseIdentifier: "effect")
        }

        func tableView(_: UITableView, numberOfRowsInSection _: Int) -> Int {
            140
        }

        func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
            let cell = tableView.dequeueReusableCell(withIdentifier: "effect", for: path)
            if let row = cell as? EffectRow {
                labels.add(row.label)
                workload.bind(row.label)
            }
            return cell
        }

        func tableView(_: UITableView, willDisplay cell: UITableViewCell, forRowAt _: IndexPath) {
            (cell as? EffectRow)?.label.resumeMotion()
        }

        func tableView(_: UITableView, didEndDisplaying cell: UITableViewCell, forRowAt _: IndexPath) {
            (cell as? EffectRow)?.label.pauseMotion()
        }
    }

    private final class EffectRow: UITableViewCell {
        let label = LYGlyphTextGradientMarqueeLabel()

        override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
            super.init(style: style, reuseIdentifier: reuseIdentifier)
            contentView.addSubview(label)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            nil
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            label.frame = CGRect(x: 12, y: 0, width: 320, height: contentView.bounds.height)
            label.layoutIfNeeded()
        }

        override func prepareForReuse() {
            super.prepareForReuse()
            label.prepareForReuse()
        }
    }
}

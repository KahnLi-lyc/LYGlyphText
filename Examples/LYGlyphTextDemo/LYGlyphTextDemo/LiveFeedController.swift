import LYGlyphText
import UIKit

@MainActor
final class LiveFeedController: UITableViewController {
    struct Report: Encodable {
        let frames: Int
        let inserted: Int
        let visible: Int
        let p50Milliseconds: Double
        let p95Milliseconds: Double
        let preparedBinds: Int
        let binds: Int
        let attachmentAllocations: Int
        let invalidatedResults: Int
        let maxConcurrentPreparations: Int
        let lateFrameMillisecondsPerSecond: Double
    }

    private struct Input: Equatable {
        let id: Int
        let revision: Int
        let width: CGFloat
        let environment: UITraitCollection
    }

    private struct Message {
        let id: Int
        var revision = 0
        var document: LYGlyphTextDocument
        var submittedAt: CFTimeInterval?
        var firstVisible = false
    }

    private static let initialCount = 24
    private static let insertionInterval = 6
    private var messages: [Message] = []
    private var displayedCount = LiveFeedController.initialCount
    private var bound: [Int: Input] = [:]
    private var generation = 0
    private var pending = Set<InputKey>()
    private var inFlight = 0
    private var maxInFlight = 0
    private var ready: [Int: (Input, LYGlyphTextPreparedLayout)] = [:]
    private var link: CADisplayLink?
    private var frameCount = 0
    private var firstTimestamp: CFTimeInterval?
    private var previousTimestamp: CFTimeInterval?
    private var lateFrameTime: CFTimeInterval = 0
    private var latencies: [Double] = []
    private var preparedBinds = 0
    private var binds = 0
    private var allocations = 0
    private var invalidatedResults = 0
    private(set) var report: Report?
    private let limit: Int
    private let enablesPreparation: Bool
    private let samples: [LYGlyphTextDocument]
    private let configuration = LYGlyphTextConfiguration(numberOfLines: 3)

    private struct InputKey: Hashable {
        let id: Int
        let revision: Int
        let width: CGFloat
        let environment: UITraitCollection

        init(_ input: Input) {
            id = input.id
            revision = input.revision
            width = input.width
            environment = input.environment
        }
    }

    init(frameLimit: Int = 600, enablesPreparation: Bool = true) throws {
        limit = frameLimit
        self.enablesPreparation = enablesPreparation
        let font = UIFont.systemFont(ofSize: 16)
        func text(_ value: String) -> NSAttributedString {
            NSAttributedString(string: value, attributes: [.font: font, .foregroundColor: UIColor.label])
        }
        let icon = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        }
        samples = try [
            LYGlyphTextDocument(segments: [.text(text("收到一条新消息。"))]),
            LYGlyphTextDocument(segments: [
                .text(text("欢迎 ")),
                .text(text("@Midnight Studio\n跨行文字动作"), actionID: "mention"),
                .text(text(" 加入聊天"))
            ]),
            LYGlyphTextDocument(segments: [
                .image(.init(id: "icon", image: icon, size: CGSize(width: 20, height: 20))),
                .text(text(" 图片和原有文字在同一行排版。")),
                .view(.init(id: "button", viewID: "button", size: CGSize(width: 48, height: 26), isInteractive: true))
            ]),
            LYGlyphTextDocument(segments: [
                .text(text("أهلاً وسهلاً 🌈 Welcome to the live feed. " + String(
                    repeating: "New messages arrive while scrolling. ",
                    count: 12
                )))
            ])
        ]
        super.init(style: .plain)
        title = "实时消息基准"
        let total = Self.initialCount + max(0, (frameLimit - 1) / Self.insertionInterval)
        messages = (0 ..< total).map { Message(id: $0, document: samples[$0 % samples.count]) }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("Use init(frameLimit:enablesPreparation:)")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 44
        tableView.register(LiveFeedCell.self, forCellReuseIdentifier: LiveFeedCell.reuseID)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard link == nil, report == nil else { return }
        let timer = CADisplayLink(target: LiveFeedTick(self), selector: #selector(LiveFeedTick.tick(_:)))
        timer.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)
        timer.add(to: .main, forMode: .common)
        link = timer
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        stop()
    }

    func stop() {
        link?.invalidate()
        link = nil
        generation += 1
        ready.removeAll()
    }

    private var provider: LYGlyphTextAttachmentViewProvider {
        if let attachmentProvider { return attachmentProvider }
        let provider = LYGlyphTextAttachmentViewProvider { [weak self] _ in
            self?.allocations += 1
            let button = UIButton(type: .system)
            button.setTitle("详情", for: .normal)
            button.addAction(UIAction { [weak self] _ in self?.title = "点击了行内按钮" }, for: .touchUpInside)
            return button
        }
        attachmentProvider = provider
        return provider
    }

    private var attachmentProvider: LYGlyphTextAttachmentViewProvider?

    private func input(for index: Int, traits: UITraitCollection) -> Input? {
        let width = tableView.bounds.width - tableView.adjustedContentInset.left
            - tableView.adjustedContentInset.right - LiveFeedCell.horizontalInset * 2
        guard width > 0 else { return nil }
        let message = messages[index]
        return Input(id: message.id, revision: message.revision, width: width, environment: traits)
    }

    private func prepareUpcoming() {
        guard enablesPreparation, inFlight < 2, link != nil else { return }
        let visible = tableView.indexPathsForVisibleRows?.map(\.row).sorted() ?? []
        guard let last = visible.last else { return }
        let upcoming = Array((last + 1) ..< min(displayedCount, last + 7))
        let queued = Array(displayedCount ..< min(messages.count, displayedCount + 2))
        let traits = tableView.traitCollection
        let cycle = generation
        // 当前视口中有新版本的行优先，然后准备即将滚入和等待插入的行。
        for index in visible + upcoming + queued {
            guard inFlight < 2, let request = input(for: index, traits: traits),
                  bound[request.id] != request, ready[request.id]?.0 != request,
                  pending.insert(InputKey(request)).inserted
            else { continue }
            let document = messages[index].document
            let configuration = configuration
            inFlight += 1
            maxInFlight = max(maxInFlight, inFlight)
            Task { [weak self] in
                let layout = await LYGlyphTextPreparedLayout.prepare(
                    document: document, configuration: configuration, width: request.width,
                    traitCollection: request.environment
                )
                guard let self else { return }
                inFlight -= 1
                pending.remove(InputKey(request))
                let current = tableView.traitCollection
                guard link != nil, generation == cycle, input(for: index, traits: current) == request else {
                    invalidatedResults += 1
                    return
                }
                ready[request.id] = (request, layout)
            }
        }
    }

    fileprivate func tick(_ displayLink: CADisplayLink) {
        let timestamp = displayLink.timestamp
        let start = firstTimestamp ?? timestamp
        firstTimestamp = start
        if let previousTimestamp {
            let refreshInterval = displayLink.targetTimestamp - timestamp
            let interval = timestamp - previousTimestamp
            if refreshInterval > 0, interval > refreshInterval * 1.5 {
                lateFrameTime += interval - refreshInterval
            }
        }
        previousTimestamp = timestamp
        frameCount += 1

        let visible = tableView.indexPathsForVisibleRows ?? []
        for path in visible {
            let index = path.row
            guard let submitted = messages[index].submittedAt, !messages[index].firstVisible,
                  timestamp >= submitted else { continue }
            messages[index].firstVisible = true
            latencies.append((timestamp - submitted) * 1000)
        }

        if frameCount >= limit {
            let sorted = latencies.sorted()
            func percentile(_ fraction: Double) -> Double {
                guard !sorted.isEmpty else { return 0 }
                return sorted[Int((Double(sorted.count - 1) * fraction).rounded(.up))]
            }
            let result = Report(
                frames: frameCount, inserted: displayedCount - Self.initialCount, visible: latencies.count,
                p50Milliseconds: percentile(0.50), p95Milliseconds: percentile(0.95),
                preparedBinds: preparedBinds, binds: binds, attachmentAllocations: allocations,
                invalidatedResults: invalidatedResults, maxConcurrentPreparations: maxInFlight,
                lateFrameMillisecondsPerSecond: lateFrameTime * 1000 / max(0.001, timestamp - start)
            )
            report = result
            if let data = try? JSONEncoder().encode(result) {
                print("LIVE-FEED \(String(decoding: data, as: UTF8.self))")
            }
            stop()
            return
        }

        if frameCount.isMultiple(of: Self.insertionInterval), displayedCount < messages.count {
            messages[displayedCount].submittedAt = CACurrentMediaTime()
            let path = IndexPath(row: displayedCount, section: 0)
            displayedCount += 1
            UIView.performWithoutAnimation { tableView.insertRows(at: [path], with: .none) }
        }
        if frameCount.isMultiple(of: 73), let index = visible.first?.row {
            messages[index].revision += 1
            messages[index].document = samples[(index + messages[index].revision) % samples.count]
            ready.removeValue(forKey: index)
            UIView.performWithoutAnimation {
                tableView.reloadRows(at: [IndexPath(row: index, section: 0)], with: .none)
            }
        }
        let maximum = max(
            0,
            tableView.contentSize.height - tableView.bounds.height + tableView.adjustedContentInset.bottom
        )
        let offset = min(maximum, tableView.contentOffset.y + 36)
        tableView.setContentOffset(CGPoint(x: 0, y: offset), animated: false)
        if let first = visible.first?.row {
            ready = ready.filter { $0.key >= first - 12 }
            bound = bound.filter { $0.key >= first - 12 }
        }
        prepareUpcoming()
    }

    override func tableView(_: UITableView, numberOfRowsInSection _: Int) -> Int {
        displayedCount
    }

    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: LiveFeedCell.reuseID, for: path)
        guard let cell = cell as? LiveFeedCell else { return cell }
        let message = messages[path.row]
        let request = input(for: path.row, traits: tableView.traitCollection)
        bound[message.id] = request
        binds += 1
        cell.label.viewProvider = provider
        cell.label.onAction = { [weak self] event in
            if event.actionID == "mention" { self?.title = "点击了提及文字" }
        }
        if let prepared = ready[message.id], prepared.0 == request {
            cell.label.apply(prepared.1)
            preparedBinds += 1
        } else {
            cell.label.configuration = configuration
            cell.label.document = message.document
        }
        return cell
    }
}

@MainActor
private final class LiveFeedTick: NSObject {
    private weak var owner: LiveFeedController?
    init(_ owner: LiveFeedController) {
        self.owner = owner
    }

    @objc func tick(_ link: CADisplayLink) {
        guard let owner else {
            link.invalidate()
            return
        }
        owner.tick(link)
    }
}

private final class LiveFeedCell: UITableViewCell {
    static let reuseID = "LiveFeed"
    static let horizontalInset: CGFloat = 16
    let label = LYGlyphTextLabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        label.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Self.horizontalInset),
            label.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -Self.horizontalInset),
            label.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8),
            label.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -8)
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("Use init(style:reuseIdentifier:)")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        label.document = nil
        label.onAction = nil
        label.viewProvider = nil
    }
}

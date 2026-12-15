import LYGlyphText
import UIKit

@MainActor
final class TextEffectsDemoController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private struct Selection {
        var palette = 0
        var flows = false
    }

    private let examples = [
        "Moonlight",
        "Midnight Studio — an intentionally long display name",
        "中英 Emoji 👨‍👩‍👧‍👦 👍🏽 🇸🇬 ❤️",
        "أهلاً وسهلاً في استوديو النص المتحرك الطويل"
    ]
    private let palettes: [[UIColor]] = [
        [.systemPink, .systemPurple, .systemBlue],
        [.systemOrange, .systemPink, .systemRed],
        [.systemTeal, .systemGreen, .systemBlue]
    ]
    private var selections = Array(repeating: Selection(), count: 4)
    private let sample = UISegmentedControl(items: ["短文本", "长文本", "Emoji", "阿拉伯语"])
    private let palette = UISegmentedControl(items: ["蓝紫", "暖色", "青绿"])
    private let motion = UISegmentedControl(items: ["静态", "流动"])
    private let table = UITableView(frame: .zero, style: .plain)

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "渐变与跑马灯"
        view.backgroundColor = .systemBackground
        sample.selectedSegmentIndex = 0
        updateControls()
        sample.accessibilityIdentifier = "textEffectsSample"
        palette.accessibilityIdentifier = "textEffectsPalette"
        motion.accessibilityIdentifier = "textEffectsMotion"
        table.accessibilityIdentifier = "textEffectsPreviews"
        sample.addTarget(self, action: #selector(selectSample), for: .valueChanged)
        palette.addTarget(self, action: #selector(updateSelection), for: .valueChanged)
        motion.addTarget(self, action: #selector(updateSelection), for: .valueChanged)

        table.dataSource = self
        table.delegate = self
        table.register(TextEffectsCell.self, forCellReuseIdentifier: TextEffectsCell.reuseID)
        table.rowHeight = 76

        let controls = UIStackView(arrangedSubviews: [sample, palette, motion])
        controls.axis = .vertical
        controls.spacing = 10
        let stack = UIStackView(arrangedSubviews: [controls, table])
        stack.axis = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        let margins = view.layoutMarginsGuide
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: margins.topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        ])
    }

    @objc private func selectSample() {
        updateControls()
        refreshVisiblePreviews()
    }

    private func updateControls() {
        let selection = selections[sample.selectedSegmentIndex]
        palette.selectedSegmentIndex = selection.palette
        motion.selectedSegmentIndex = selection.flows ? 1 : 0
    }

    @objc private func updateSelection() {
        selections[sample.selectedSegmentIndex] = Selection(
            palette: palette.selectedSegmentIndex, flows: motion.selectedSegmentIndex == 1
        )
        let style = selectedStyle
        for case let cell as TextEffectsCell in table.visibleCells {
            cell.updateStyle(style)
        }
    }

    private func refreshVisiblePreviews() {
        for cell in table.visibleCells {
            guard let cell = cell as? TextEffectsCell, let index = table.indexPath(for: cell) else { continue }
            configure(cell, row: index.row)
        }
    }

    private func configure(_ cell: TextEffectsCell, row: Int) {
        let index = sample.selectedSegmentIndex
        let example = row < 3 ? index : (row - 3) % examples.count
        cell.configure(text: examples[example], style: selectedStyle, mode: row % 3)
    }

    private var selectedStyle: LYGlyphTextGradientStyle {
        let selection = selections[sample.selectedSegmentIndex]
        return LYGlyphTextGradientStyle(
            colors: palettes[selection.palette], motion: selection.flows ? .flowing(duration: 2) : .static
        )
    }

    func tableView(_: UITableView, numberOfRowsInSection _: Int) -> Int {
        63
    }

    func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: TextEffectsCell.reuseID, for: path)
        if let cell = cell as? TextEffectsCell { configure(cell, row: path.row) }
        return cell
    }

    func tableView(_: UITableView, willDisplay cell: UITableViewCell, forRowAt _: IndexPath) {
        (cell as? TextEffectsCell)?.setMotionActive(true)
    }

    func tableView(_: UITableView, didEndDisplaying cell: UITableViewCell, forRowAt _: IndexPath) {
        (cell as? TextEffectsCell)?.setMotionActive(false)
    }
}

private final class TextEffectsCell: UITableViewCell {
    static let reuseID = "TextEffects"
    private let name = UILabel()
    private let gradient = LYGlyphTextGradientLabel()
    private let marquee = LYGlyphTextMarqueeLabel()
    private let combined = LYGlyphTextGradientMarqueeLabel()
    private var mode: Int?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        name.font = .preferredFont(forTextStyle: .caption1)
        name.adjustsFontForContentSizeCategory = true
        name.textColor = .secondaryLabel
        let examples = [gradient, marquee, combined] as [UILabel]
        for (index, label) in examples.enumerated() {
            label.font = .preferredFont(forTextStyle: .title3)
            label.adjustsFontForContentSizeCategory = true
            label.accessibilityIdentifier = ["gradientPreview", "marqueePreview", "combinedPreview"][index]
        }
        let stack = UIStackView(arrangedSubviews: [name] + examples)
        stack.axis = .vertical
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        let guide = contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            stack.centerYAnchor.constraint(equalTo: guide.centerYAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("Use init(style:reuseIdentifier:)")
    }

    func configure(text: String, style: LYGlyphTextGradientStyle, mode: Int) {
        self.mode = mode
        name.text = ["渐变", "跑马灯", "渐变与跑马灯"][mode]
        gradient.isHidden = mode != 0
        marquee.isHidden = mode != 1
        combined.isHidden = mode != 2
        switch mode {
        case 0: gradient.text = text
        case 1: marquee.text = text
        default: combined.text = text
        }
        updateStyle(style)
    }

    func updateStyle(_ style: LYGlyphTextGradientStyle) {
        switch mode {
        case 0: gradient.gradientStyle = style
        case 2: combined.gradientStyle = style
        default: break
        }
    }

    func setMotionActive(_ active: Bool) {
        if active {
            switch mode {
            case 0: gradient.resumeMotion()
            case 1: marquee.resumeMotion()
            case 2: combined.resumeMotion()
            default: break
            }
        } else {
            gradient.pauseMotion()
            marquee.pauseMotion()
            combined.pauseMotion()
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        mode = nil
        gradient.prepareForReuse()
        marquee.prepareForReuse()
        combined.prepareForReuse()
    }
}

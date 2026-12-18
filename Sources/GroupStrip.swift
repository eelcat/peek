import AppKit

/// 分類を横に並べて、押して切り替える帯。入りきらない分は右端の「ほか」に畳む。
final class GroupStrip: NSView {
    struct Item {
        let name: String?   // nil＝すべて
        let title: String
    }

    var onChoose: ((String?) -> Void)?
    private var items: [Item] = []
    private var selected: String?
    private var buttons: [NSButton] = []
    private let more = NSPopUpButton(frame: .zero, pullsDown: true)
    private let gap: CGFloat = 2

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        more.bezelStyle = .accessoryBarAction
        more.font = .systemFont(ofSize: 13)
        more.target = self
        more.action = #selector(moreChosen)
        more.isHidden = true
        addSubview(more)
        setContentHuggingPriority(.init(1), for: .horizontal)
        setContentCompressionResistancePriority(.init(1), for: .horizontal)
        // 狭い窓でも「ほか」に今の分類の名前が読める幅は残す
        let minWidth = widthAnchor.constraint(greaterThanOrEqualToConstant: 132)
        minWidth.priority = .init(740)
        minWidth.isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 26) }

    func set(items: [Item], selected: String?) {
        self.items = items
        self.selected = selected
        buttons.forEach { $0.removeFromSuperview() }
        buttons = items.enumerated().map { i, it in
            let b = NSButton(title: it.title, target: self, action: #selector(pressed(_:)))
            b.bezelStyle = .accessoryBarAction
            b.setButtonType(.pushOnPushOff)
            b.tag = i
            let on = it.name == selected
            b.state = on ? .on : .off
            b.font = .systemFont(ofSize: 13, weight: on ? .semibold : .regular)
            b.sizeToFit()
            addSubview(b)
            return b
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        let widths = buttons.map { ceil($0.frame.width) }
        let total = widths.reduce(0, +) + gap * CGFloat(max(0, buttons.count - 1))
        var shown = buttons.count
        if total > w {
            // 「ほか」の幅を先に取り、入る分だけ並べる
            setMore(hidden: Array(items.indices))
            let moreW = ceil(more.frame.width)
            var x: CGFloat = 0
            shown = 0
            for bw in widths {
                if x + bw > w - moreW - gap { break }
                x += bw + gap
                shown += 1
            }
        }
        var x: CGFloat = 0
        for (i, b) in buttons.enumerated() {
            b.isHidden = i >= shown
            guard i < shown else { continue }
            b.frame = NSRect(x: x, y: floor((h - b.frame.height) / 2), width: widths[i], height: b.frame.height)
            x += widths[i] + gap
        }
        if shown < buttons.count {
            setMore(hidden: Array(shown..<buttons.count))
            more.isHidden = false
            more.frame = NSRect(x: x, y: floor((h - more.frame.height) / 2), width: min(ceil(more.frame.width), max(0, w - x)), height: more.frame.height)
        } else {
            more.isHidden = true
        }
    }

    /// 「ほか」の中身（畳んだ分類）。選んでいる分類が畳まれている時は、その名前を題に出す
    private func setMore(hidden: [Int]) {
        more.removeAllItems()
        let cur = hidden.first { items[$0].name == selected }
        more.addItem(withTitle: cur.map { items[$0].title } ?? "ほか \(hidden.count)")
        for i in hidden {
            more.addItem(withTitle: items[i].title)
            more.lastItem?.tag = i
            more.lastItem?.state = items[i].name == selected ? .on : .off
        }
        more.font = .systemFont(ofSize: 13, weight: cur == nil ? .regular : .semibold)
        more.sizeToFit()
    }

    @objc private func pressed(_ b: NSButton) {
        guard items.indices.contains(b.tag) else { return }
        onChoose?(items[b.tag].name)
    }

    @objc private func moreChosen() {
        guard let it = more.selectedItem, more.indexOfSelectedItem > 0, items.indices.contains(it.tag) else { return }
        onChoose?(items[it.tag].name)
    }
}

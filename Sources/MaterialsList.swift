import AppKit

/// 「資料」タブの左: 種類と件数だけ（概要・ノート・決めたこと…）。選ぶと右に一覧が出る
final class MaterialCategories: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    struct Category { let key: String; let title: String; let count: Int? }

    let table = NSTableView()
    let scroll = NSScrollView()
    var onSelect: ((String) -> Void)?
    private(set) var selected = "overview"
    private var rows: [Category] = []
    private var hint: String?
    private var suppress = false

    override init() {
        super.init()
        table.addTableColumn(NSTableColumn(identifier: .init("k")))
        table.headerView = nil
        table.style = .sourceList
        table.rowHeight = 36
        table.dataSource = self
        table.delegate = self
        scroll.documentView = table
    }

    /// sections が空ならプロジェクトを選ぶ案内だけ
    func set(_ sections: [MaterialSection], hint h: String?) {
        hint = sections.isEmpty ? h : nil
        rows = sections.isEmpty ? [] : [Category(key: "overview", title: "概要", count: nil)]
            + sections.map { Category(key: $0.key, title: $0.title, count: $0.items.count) }
        if !rows.contains(where: { $0.key == selected }) { selected = "overview" }
        suppress = true
        table.reloadData()
        if let i = rows.firstIndex(where: { $0.key == selected }) { table.selectRowIndexes([i], byExtendingSelection: false) }
        suppress = false
    }

    /// 右の「すべて（82）›」から選ぶ時
    func select(_ key: String) {
        guard let i = rows.firstIndex(where: { $0.key == key }) else { return }
        selected = key
        table.selectRowIndexes([i], byExtendingSelection: false)   // 選択の通知で onSelect が走る
        table.scrollRowToVisible(i)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { hint == nil ? rows.count : 1 }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { hint == nil }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let c = tableView.makeView(withIdentifier: .init("cat"), owner: self) as? CountCell ?? {
            let c = CountCell(); c.identifier = .init("cat"); return c
        }()
        if let hint {
            c.label.stringValue = hint
            c.label.textColor = .secondaryLabelColor
            c.count.stringValue = ""
        } else {
            c.label.stringValue = rows[row].title
            c.label.textColor = .labelColor
            c.count.stringValue = rows[row].count.map(String.init) ?? ""
        }
        return c
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !suppress, hint == nil else { return }
        let r = table.selectedRow
        guard r >= 0, r < rows.count else { return }
        selected = rows[r].key
        onSelect?(selected)
    }
}

/// 名前と、右端に寄せた件数
final class CountCell: NSTableCellView {
    let label = makeLabel("", size: 13)
    let count = makeLabel("", size: 12, color: .secondaryLabelColor)

    override init(frame: NSRect) {
        super.init(frame: frame)
        count.alignment = .right
        count.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        count.setContentCompressionResistancePriority(.required, for: .horizontal)
        addSubview(label)
        addSubview(count)
        textField = label
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: count.leadingAnchor, constant: -8),
            count.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            count.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }
}

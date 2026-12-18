import AppKit

/// ⌘P の小窓。いまの画面の前面に出し、背景は少し暗くする
final class QuickOpenView: NSView, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let index: FileIndex
    private let history: [String]
    var onOpen: ((URL) -> Void)?
    var onClose: (() -> Void)?

    private let panel = NSVisualEffectView()
    private let field = NSTextField()
    private let table = NSTableView()
    private let scroll = NSScrollView()
    private let empty = makeLabel("見つかりません", size: 13, color: .secondaryLabelColor)
    private var results: [FileEntry] = []
    /// いま見ているプロジェクト（nil＝見るフォルダ全体）
    private let scope: String?

    init(index: FileIndex, history: [String], scope: String?) {
        self.index = index
        self.history = history
        self.scope = scope
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.18).cgColor

        panel.material = .popover
        panel.blendingMode = .withinWindow
        panel.state = .active
        panel.wantsLayer = true
        panel.layer?.cornerRadius = 10
        panel.layer?.masksToBounds = true
        panel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(panel)

        field.placeholderString = scope.map { "\($0) の中のファイル名の一部（例: man pdf）" } ?? "ファイル名の一部（例: man pdf）"
        field.font = .systemFont(ofSize: 17)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.delegate = self
        field.cell?.isScrollable = true
        field.translatesAutoresizingMaskIntoConstraints = false

        let col = NSTableColumn(identifier: .init("q"))
        table.addTableColumn(col)
        table.headerView = nil
        table.rowHeight = 44
        table.style = .plain
        table.backgroundColor = .clear
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        table.refusesFirstResponder = true
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let line = separator()
        let hint = makeLabel("↑↓ で選ぶ · Enter で開く · Esc で閉じる", size: 11, color: .tertiaryLabelColor)
        empty.isHidden = true
        for v in [field, line, scroll, hint, empty] as [NSView] { panel.addSubview(v) }
        NSLayoutConstraint.activate([
            panel.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor, constant: 56),
            panel.centerXAnchor.constraint(equalTo: centerXAnchor),
            panel.widthAnchor.constraint(equalToConstant: 620),
            panel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),
            field.topAnchor.constraint(equalTo: panel.topAnchor, constant: 14),
            field.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 18),
            field.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -18),
            line.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 12),
            line.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: line.bottomAnchor, constant: 4),
            scroll.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 6),
            scroll.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -6),
            scroll.heightAnchor.constraint(equalToConstant: 44 * 8),
            empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            empty.topAnchor.constraint(equalTo: scroll.topAnchor, constant: 24),
            hint.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 8),
            hint.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 18),
            hint.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -10),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func begin(query: String = "") {
        field.stringValue = query
        update()
        window?.makeFirstResponder(field)
    }

    /// 外側をクリックしたら閉じる
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if !panel.frame.contains(p) { onClose?() }
    }

    private var boost: [String: Int] {
        var b: [String: Int] = [:]
        for (i, p) in history.prefix(20).enumerated() {
            if let rel = index.relOf(p) { b[rel] = 250 - i * 10 }
        }
        return b
    }

    private func update() {
        let q = field.stringValue.trimmingCharacters(in: .whitespaces)
        if q.isEmpty {
            // 空の時: 最近開いた物 → 最近変わった物
            var seen = Set<String>()
            var list: [FileEntry] = []
            let prefix = scope.map { $0.lowercased() + "/" }
            let pool = index.recent.lazy.filter { prefix == nil || $0.key.hasPrefix(prefix!) }.prefix(3000)
            let byPath = Dictionary(pool.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
            for p in history.prefix(12) {
                if let e = byPath[p] { list.append(e); seen.insert(p) }
            }
            for e in pool.prefix(40) where !seen.contains(e.path) { list.append(e) }
            show(Array(list.prefix(40)))
        } else {
            index.search(q, boost: boost, within: scope) { [weak self] in self?.show($0) }
        }
    }

    private func show(_ r: [FileEntry]) {
        results = r
        table.reloadData()
        empty.isHidden = !r.isEmpty
        if !r.isEmpty {
            table.selectRowIndexes([0], byExtendingSelection: false)
            table.scrollRowToVisible(0)
        }
    }

    func controlTextDidChange(_ obj: Notification) { update() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        switch sel {
        case #selector(NSResponder.moveDown(_:)): move(1); return true
        case #selector(NSResponder.moveUp(_:)): move(-1); return true
        case #selector(NSResponder.insertNewline(_:)): openSelected(); return true
        case #selector(NSResponder.cancelOperation(_:)): onClose?(); return true
        default: return false
        }
    }

    private func move(_ d: Int) {
        guard !results.isEmpty else { return }
        let r = min(max(table.selectedRow + d, 0), results.count - 1)
        table.selectRowIndexes([r], byExtendingSelection: false)
        table.scrollRowToVisible(r)
    }

    private func openSelected() {
        let r = table.selectedRow
        guard r >= 0, r < results.count else { return }
        onOpen?(results[r].url)
    }

    @objc private func clicked() {
        let r = table.clickedRow
        guard r >= 0, r < results.count else { return }
        onOpen?(results[r].url)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { results.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let e = results[row]
        let c = tableView.makeView(withIdentifier: .init("q"), owner: self) as? FileCell ?? {
            let c = FileCell(); c.identifier = .init("q"); return c
        }()
        c.name.stringValue = e.name
        c.name.font = .systemFont(ofSize: 14)
        c.sub.stringValue = (e.dir.isEmpty ? index.root.lastPathComponent : e.dir) + " · " + Fmt.when(e.mtime)
        c.icon.image = Icons.file(e.name)
        return c
    }
}

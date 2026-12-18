import AppKit

/// 一覧から開いた時の並び（前・次と「‹ 一覧」に使う）。ブラウザで開く物は入れない
struct ListContext {
    let title: String
    let items: [MaterialItem]
    var index: Int
    var current: MaterialItem { items[index] }
}

/// Enter で開ける表
final class EnterTableView: NSTableView {
    var onEnter: (() -> Void)?
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 { onEnter?() } else { super.keyDown(with: event) }
    }
}

/// 「資料」の右側: 概要（種類ごとの新しい 3 件）か、1 種類の全部（新しい順・月の小見出し・絞り込み）。題は切らない（長ければ 2 行）
final class MaterialsPage: NSView, NSTableViewDataSource, NSTableViewDelegate {
    enum Row {
        case lead(String)
        case section(key: String, title: String, count: Int)
        case month(String)
        case item(MaterialItem, list: String)
        case tiles([MaterialItem], list: String, portrait: Bool)   // 縮小図の 1 段
        case empty(String)
    }

    /// 並び替え（図・見本と PDF）
    enum Sort: String, CaseIterable {
        case group, newest, oldest, name
        var label: String {
            switch self {
            case .group: return "分類ごと"
            case .newest: return "更新が新しい順"
            case .oldest: return "更新が古い順"
            case .name: return "名前順"
            }
        }
    }

    /// 図・見本と PDF は縮小図で並べる（PDF は縦長）。お気に入りは両方が混ざる
    private static func isGrid(_ key: String) -> Bool { key == "figures" || key == "pdfs" || key == "favorites" }
    private static func isPortrait(_ key: String) -> Bool { key == "pdfs" }
    private static func isPDF(_ it: MaterialItem) -> Bool { it.url.pathExtension.lowercased() == "pdf" }

    /// 並び替えと分類の絞り込みが使える種類か
    var hasTools: Bool { key == "figures" || key == "pdfs" }
    private(set) var sort: Sort = .group
    private(set) var groupFilter: String?

    private func loadSort() {
        // 図・見本は中身で分けて、PDF は番号の付いた名前の順が読みやすい
        sort = Sort(rawValue: defaults.string(forKey: "sort.\(key)") ?? "") ?? (key == "pdfs" ? .name : .group)
    }

    func setSort(_ s: Sort) {
        sort = s
        defaults.set(s.rawValue, forKey: "sort.\(key)")
        rebuild(keepScroll: false)
    }

    func setGroupFilter(_ g: String?) {
        groupFilter = g
        rebuild(keepScroll: false)
    }

    /// 今の種類にある分類と件数（名前順・未分類は最後）
    var groupCounts: [(name: String, count: Int)] {
        guard let s = sections.first(where: { $0.key == key }) else { return [] }
        let d = Dictionary(grouping: s.items) { Marks.shared.group($0.url) }
        return orderedGroups(Array(d.keys)).map { ($0, d[$0]?.count ?? 0) }
    }

    private func orderedGroups(_ names: [String]) -> [String] {
        names.sorted { a, b in
            if a == Marks.ungrouped { return false }
            if b == Marks.ungrouped { return true }
            return a.localizedStandardCompare(b) == .orderedAscending
        }
    }

    private func columns(portrait: Bool) -> Int {
        let w = max(300, bounds.width - TileRowCell.margin * 2)
        let minW: CGFloat = portrait ? 170 : 250
        return max(1, Int((w + TileRowCell.gap) / (minW + TileRowCell.gap)))
    }

    private func chunks(_ items: [MaterialItem], _ n: Int) -> [[MaterialItem]] {
        stride(from: 0, to: items.count, by: n).map { Array(items[$0..<min($0 + n, items.count)]) }
    }

    var onOpen: ((ListContext) -> Void)?
    var onShowCategory: ((String) -> Void)?
    private(set) var key = "overview"
    private(set) var sections: [MaterialSection] = []
    private var lead = ""
    private var filterText = ""
    private var filtered: [MaterialItem] = []
    private var rows: [Row] = []
    private let table = EnterTableView()
    private let scroll = NSScrollView()
    private var heights: [Int: CGFloat] = [:]
    private var lastWidth: CGFloat = 0
    private var lastColumns = (0, 0)
    private var signature = 0

    init() {
        super.init(frame: .zero)
        table.addTableColumn(NSTableColumn(identifier: .init("p")))
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = .textBackgroundColor
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        table.onEnter = { [weak self] in guard let self else { return }; self.activate(self.table.selectedRow) }
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.backgroundColor = .textBackgroundColor
        fill(scroll)
    }

    required init?(coder: NSCoder) { fatalError() }

    var title: String { sections.first { $0.key == key }?.title ?? "" }
    var count: Int? { key == "overview" ? nil : sections.first { $0.key == key }?.items.count }

    /// 種類が替わった時は絞り込みと位置を戻す。同じ種類（中身の更新）なら保つ
    func set(lead l: String, sections s: [MaterialSection], key k: String) {
        let same = k == key
        // 中身が同じなら作り直さない（ほかの作業でファイルが変わるたびに枠を入れ替えると、押した瞬間に消えて押せなくなる）
        var hasher = Hasher()
        hasher.combine(l)
        hasher.combine(Marks.shared.revision)
        for sec in s {
            hasher.combine(sec.key)
            for it in sec.items { hasher.combine(it.title); hasher.combine(it.sub); hasher.combine(it.url) }
        }
        let sig = hasher.finalize()
        if same && sig == signature && !rows.isEmpty { return }
        signature = sig
        lead = l
        sections = s
        key = s.contains(where: { $0.key == k }) ? k : "overview"
        if !same {
            filterText = ""
            groupFilter = nil
        }
        loadSort()
        // 選んでいた分類の物が無くなったら「すべて」へ
        if let g = groupFilter, !groupCounts.contains(where: { $0.name == g }) { groupFilter = nil }
        rebuild(keepScroll: same)
    }

    func setFilter(_ s: String) {
        filterText = s
        rebuild(keepScroll: false)
    }

    var filter: String { filterText }

    func focus() { window?.makeFirstResponder(table) }

    /// 戻った時に、さっき開いていた物を選んでおく
    func select(url: URL) {
        guard let i = rows.firstIndex(where: {
            switch $0 {
            case .item(let it, _): return it.url == url
            case .tiles(let items, _, _): return items.contains { $0.url == url }
            default: return false
            }
        }) else { return }
        if case .item = rows[i] { table.selectRowIndexes([i], byExtendingSelection: false) }
        table.scrollRowToVisible(i)
    }

    private func rebuild(keepScroll: Bool) {
        var out: [Row] = []
        if key == "overview" {
            if !lead.isEmpty { out.append(.lead(lead)) }
            for k in Materials.overviewOrder {
                guard let s = sections.first(where: { $0.key == k }) else { continue }
                out.append(.section(key: s.key, title: s.title, count: s.items.count))
                if s.key == "favorites" {
                    // HTML は横長、PDF は縦長で段を分ける
                    for p in [false, true] {
                        let part = s.items.filter { Self.isPDF($0) == p }
                        if !part.isEmpty { out.append(.tiles(Array(part.prefix(columns(portrait: p))), list: s.key, portrait: p)) }
                    }
                    continue
                }
                if Self.isGrid(s.key) {
                    let p = Self.isPortrait(s.key)
                    out.append(.tiles(Array(s.items.prefix(columns(portrait: p))), list: s.key, portrait: p))
                    continue
                }
                let n = s.key == "notes" ? s.items.count : 3
                out += s.items.prefix(n).map { .item($0, list: s.key) }
            }
        } else if let s = sections.first(where: { $0.key == key }) {
            let words = filterText.lowercased().split(whereSeparator: { $0 == " " || $0 == "　" }).map(String.init)
            filtered = words.isEmpty ? s.items : s.items.filter { it in
                let hay = (it.title + " " + it.sub).lowercased()
                return words.allSatisfy { hay.contains($0) }
            }
            if hasTools, let g = groupFilter { filtered = filtered.filter { Marks.shared.group($0.url) == g } }
            let portrait = Self.isPortrait(key)
            func tiles(_ items: [MaterialItem], portrait p: Bool) -> [Row] {
                chunks(items, columns(portrait: p)).map { .tiles($0, list: "filtered", portrait: p) }
            }
            /// 新しい順・古い順: 月の小見出しごとに段を分ける
            func byMonth(grid: Bool) {
                var lastMonth = ""
                var group: [MaterialItem] = []
                func flush() {
                    out += tiles(group, portrait: portrait)
                    group = []
                }
                for it in filtered {
                    if let d = it.date {
                        let m = Fmt.month(d)
                        if m != lastMonth { flush(); out.append(.month(m)); lastMonth = m }
                    }
                    if grid { group.append(it) } else { out.append(.item(it, list: "filtered")) }
                }
                flush()
            }
            if key == "favorites" {
                let html = filtered.filter { !Self.isPDF($0) }, pdf = filtered.filter { Self.isPDF($0) }
                filtered = html + pdf          // 前・次は見えている順に
                out += tiles(html, portrait: false) + tiles(pdf, portrait: true)
            } else if hasTools {
                let date: (MaterialItem) -> Date = { $0.date ?? .distantPast }
                switch sort {
                case .group:
                    let d = Dictionary(grouping: filtered) { Marks.shared.group($0.url) }
                    let names = orderedGroups(Array(d.keys))
                    filtered = names.flatMap { d[$0] ?? [] }
                    for n in names {
                        let items = d[n] ?? []
                        out.append(.month("\(n)　\(items.count)"))
                        out += tiles(items, portrait: portrait)
                    }
                case .name:
                    filtered.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                    out += tiles(filtered, portrait: portrait)
                case .newest:
                    filtered.sort { date($0) > date($1) }
                    byMonth(grid: true)
                case .oldest:
                    filtered.sort { date($0) < date($1) }
                    byMonth(grid: true)
                }
            } else {
                byMonth(grid: false)
            }
            if filtered.isEmpty { out.append(.empty(words.isEmpty ? "まだありません" : "「\(filterText)」に合う物はありません")) }
        }
        // 選んでいた物は行の番号でなく中身で選び直す（上に新しい物が足されてもずれない）
        var selectedURL: URL?
        let r = table.selectedRow
        if r >= 0, r < rows.count, case .item(let it, _) = rows[r] { selectedURL = it.url }
        rows = out
        heights = [:]
        let origin = scroll.contentView.bounds.origin
        table.reloadData()
        table.deselectAll(nil)
        if keepScroll, let u = selectedURL,
           let i = rows.firstIndex(where: { if case .item(let it, _) = $0 { return it.url == u } else { return false } }) {
            table.selectRowIndexes([i], byExtendingSelection: false)
        }
        table.scroll(keepScroll ? origin : .zero)
    }

    private func context(_ list: String, _ item: MaterialItem) -> ListContext? {
        let source: [MaterialItem]
        let name: String
        if list == "filtered" {
            source = filtered
            name = title
        } else if let s = sections.first(where: { $0.key == list }) {
            source = s.items      // 前・次は概要から開いてもその種類の中を移る
            name = "概要"          // 戻る先は概要
        } else { return nil }
        let items = source.filter { !$0.external }
        guard let i = items.firstIndex(where: { $0.url == item.url }) else { return nil }
        return ListContext(title: name, items: items, index: i)
    }

    @objc private func clicked() { activate(table.clickedRow) }

    /// 画面の確認用: n 件目（0 から）を開く
    func checkOpen(_ n: Int) {
        let items = rows.indices.filter { if case .item = rows[$0] { return true } else { return false } }
        if items.indices.contains(n) { activate(items[n]) }
    }

    /// 画面の確認用: 最初の縮小図の真ん中を、本物と同じ道（窓への mouse イベント）で押す
    func checkClickFirstTile() {
        func find(_ v: NSView) -> TileView? {
            if let t = v as? TileView { return t }
            for s in v.subviews { if let f = find(s) { return f } }
            return nil
        }
        guard let t = find(table), let w = window else { return }
        let p = t.convert(NSPoint(x: t.bounds.midX, y: t.bounds.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                w.sendEvent(e)
            }
        }
    }

    /// 画面の確認用: 最初の縮小図の星を押す・右クリックの中身を出す
    private func firstTile() -> TileView? {
        func find(_ v: NSView) -> TileView? {
            if let t = v as? TileView { return t }
            for s in v.subviews { if let f = find(s) { return f } }
            return nil
        }
        return find(table)
    }

    /// 星を本物と同じ道（窓への mouse イベント）で押す
    func checkStarFirstTile() {
        guard let t = firstTile(), let w = window else { return }
        let p = t.star.convert(NSPoint(x: t.star.bounds.midX, y: t.star.bounds.midY), to: nil)
        func ev(_ type: NSEvent.EventType) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        }
        // ボタンは押している間 mouse up を待つので、先に並べておく
        if let up = ev(.leftMouseUp) { NSApp.postEvent(up, atStart: false) }
        if let down = ev(.leftMouseDown) { w.sendEvent(down) }
    }

    /// 右クリックのメニューの「分類」を、本物の項目で動かす（付け替え → 新しい分類…）
    func checkGroupActions() {
        func groupMenu() -> NSMenu? {
            guard let t = firstTile(), let w = window,
                  let e = NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return nil }
            return t.menu(for: e)?.item(withTitle: "分類")?.submenu
        }
        guard let sub = groupMenu(), let i = sub.items.firstIndex(where: { $0.title == "設計・仕組み" }) else { return }
        sub.performActionForItem(at: i)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            guard let sub2 = groupMenu(), let j = sub2.items.firstIndex(where: { $0.title == "新しい分類…" }) else { return }
            // 出たダイアログに名前を入れて「追加」を押す
            let timer = Timer(timeInterval: 0.7, repeats: false) { _ in
                guard let w = NSApp.modalWindow, let root = w.contentView else { return }
                func find<T: NSView>(_ v: NSView, _ ok: (T) -> Bool) -> T? {
                    if let t = v as? T, ok(t) { return t }
                    for s in v.subviews { if let f: T = find(s, ok) { return f } }
                    return nil
                }
                let field: NSTextField? = find(root) { $0.isEditable }
                field?.stringValue = "確認用の分類"
                let add: NSButton? = find(root) { $0.title == "追加" }
                add?.performClick(nil)
            }
            RunLoop.main.add(timer, forMode: .common)
            sub2.performActionForItem(at: j)
        }
    }

    func checkMenuFirstTile() {
        guard let t = firstTile(), let w = window, let e = NSApp.currentEvent ?? NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1),
              let m = t.menu(for: e) else { return }
        m.popUp(positioning: nil, at: NSPoint(x: t.bounds.midX, y: t.bounds.midY), in: t)
    }

    private func open(_ it: MaterialItem, list: String) {
        if it.external { NSWorkspace.shared.open(it.url); return }
        if let c = context(list, it) { onOpen?(c) }
    }

    private func activate(_ r: Int) {
        guard r >= 0, r < rows.count else { return }
        switch rows[r] {
        case .section(let k, _, _):
            onShowCategory?(k)
        case .item(let it, let list):
            open(it, list: list)
        default:
            break
        }
    }

    // 幅が変わったら行の高さ（題の折り返し）を測り直す
    override func layout() {
        super.layout()
        if abs(bounds.width - lastWidth) > 0.5 {
            lastWidth = bounds.width
            let cols = (columns(portrait: false), columns(portrait: true))
            if cols != lastColumns {
                // 列の数が変わった時だけ並べ直す（layout の中で表を作り直さない）
                lastColumns = cols
                DispatchQueue.main.async { [weak self] in self?.rebuild(keepScroll: true) }
            } else {
                heights = [:]
                table.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<rows.count))
            }
        }
    }

    // MARK: 表

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if case .item = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        switch rows[row] {
        case .lead: return 40
        case .section: return 52
        case .month: return 40
        case .empty: return 80
        case .tiles(_, _, let portrait):
            return TileRowCell.height(width: tableView.bounds.width, columns: columns(portrait: portrait), portrait: portrait)
        case .item(let it, _):
            if let h = heights[row] { return h }
            let w = max(200, tableView.bounds.width - PageItemCell.textInset)
            let r = (it.title as NSString).boundingRect(with: NSSize(width: w, height: 1000), options: [.usesLineFragmentOrigin],
                                                        attributes: [.font: PageItemCell.titleFont])
            let line = NSLayoutManager().defaultLineHeight(for: PageItemCell.titleFont)
            let h = 12 + min(ceil(r.height), ceil(line * 2)) + 3 + 16 + 12
            heights[row] = h
            return h
        }
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        func cell<T: NSTableCellView>(_ id: String, _ make: () -> T) -> T {
            tableView.makeView(withIdentifier: .init(id), owner: self) as? T ?? { let c = make(); c.identifier = .init(id); return c }()
        }
        switch rows[row] {
        case .lead(let t):
            let c = cell("pl") { TextRowCell(size: 12, weight: .regular, color: .secondaryLabelColor, line: false) }
            c.label.stringValue = t
            return c
        case .section(_, let t, let n):
            let c = cell("ps") { SectionCell() }
            c.label.stringValue = t
            c.more.stringValue = "すべて（\(n)）›"
            return c
        case .month(let m):
            let c = cell("pm") { TextRowCell(size: 12, weight: .semibold, color: .secondaryLabelColor, line: true) }
            c.label.stringValue = m
            return c
        case .empty(let t):
            let c = cell("pe") { TextRowCell(size: 13, weight: .regular, color: .secondaryLabelColor, line: false) }
            c.label.stringValue = t
            return c
        case .tiles(let items, let list, let portrait):
            let c = cell("pt") { TileRowCell() }
            c.configure(items, columns: columns(portrait: portrait), portrait: portrait) { [weak self] it in self?.open(it, list: list) }
            return c
        case .item(let it, _):
            let c = cell("pi") { PageItemCell() }
            c.title.stringValue = it.title
            c.sub.stringValue = it.sub
            c.icon.image = it.external ? NSImage(systemSymbolName: "arrow.up.right.square", accessibilityDescription: nil) : Icons.file(it.url.lastPathComponent)
            return c
        }
    }
}

/// 縮小図の 1 段（幅いっぱいに同じ幅で並べる）
final class TileRowCell: NSTableCellView {
    static let margin: CGFloat = 16
    static let gap: CGFloat = 16
    private var tiles: [TileView] = []
    private var columns = 1

    static func tileWidth(_ width: CGFloat, _ columns: Int) -> CGFloat {
        (width - margin * 2 - gap * CGFloat(columns - 1)) / CGFloat(columns)
    }

    static func ratio(portrait: Bool) -> CGFloat { portrait ? 1.41 : 0.67 }
    static func thumbHeight(_ w: CGFloat, portrait: Bool) -> CGFloat { floor(w * ratio(portrait: portrait)) }

    /// 縮小図＋題 2 行＋日付＋下の余白
    static func height(width: CGFloat, columns: Int, portrait: Bool) -> CGFloat {
        thumbHeight(tileWidth(width, columns), portrait: portrait) + 8 + 36 + 2 + 15 + 22
    }

    func configure(_ items: [MaterialItem], columns n: Int, portrait: Bool, click: @escaping (MaterialItem) -> Void) {
        tiles.forEach { $0.removeFromSuperview() }
        columns = n
        tiles = items.map { it in TileView(item: it, portrait: portrait) { click(it) } }
        tiles.forEach { addSubview($0) }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let w = Self.tileWidth(bounds.width, columns)
        for (i, t) in tiles.enumerated() {
            t.frame = NSRect(x: Self.margin + CGFloat(i) * (w + Self.gap), y: 22, width: w, height: max(0, bounds.height - 22))
        }
    }
}

/// 縮小図 1 枚: 絵・題（2 行まで）・日付と場所。押すと開く
final class TileView: NSView {
    private let box = NSBox()
    private let imageView = NSImageView()
    private let title = NSTextField(wrappingLabelWithString: "")
    private let sub = makeLabel("", size: 11, color: .secondaryLabelColor)
    fileprivate let star = NSButton()
    private let click: () -> Void
    private let url: URL

    // 題の折り返しの幅を伝える（1 行なら日付がすぐ下に来る）
    override func layout() {
        title.preferredMaxLayoutWidth = max(0, bounds.width - 24)   // 右の星の分を引く
        super.layout()
    }

    init(item: MaterialItem, portrait: Bool, click: @escaping () -> Void) {
        self.click = click
        url = item.url
        super.init(frame: .zero)
        box.boxType = .custom
        box.borderWidth = 1
        box.borderColor = .separatorColor
        box.fillColor = .underPageBackgroundColor
        box.cornerRadius = 0
        box.titlePosition = .noTitle
        box.contentViewMargins = .zero
        box.translatesAutoresizingMaskIntoConstraints = false
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.imageAlignment = portrait ? .alignCenter : .alignTop
        box.contentView = imageView

        title.font = .systemFont(ofSize: 13)
        title.maximumNumberOfLines = 2
        title.lineBreakMode = .byWordWrapping
        title.cell?.truncatesLastVisibleLine = true
        title.translatesAutoresizingMaskIntoConstraints = false
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        title.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        title.stringValue = item.title
        sub.stringValue = item.sub
        sub.lineBreakMode = .byTruncatingMiddle

        // お気に入りの星（題の右。塗り＝入っている）
        let fav = Marks.shared.isFavorite(item.url)
        star.image = NSImage(systemSymbolName: fav ? "star.fill" : "star", accessibilityDescription: fav ? "お気に入りから外す" : "お気に入りに入れる")
        star.contentTintColor = fav ? .systemYellow : .tertiaryLabelColor
        star.isBordered = false
        star.imagePosition = .imageOnly
        star.target = self
        star.action = #selector(toggleFavorite)
        star.toolTip = fav ? "お気に入りから外す" : "お気に入りに入れる"
        star.translatesAutoresizingMaskIntoConstraints = false

        for v in [box, title, sub, star] as [NSView] { addSubview(v) }
        NSLayoutConstraint.activate([
            box.topAnchor.constraint(equalTo: topAnchor),
            box.leadingAnchor.constraint(equalTo: leadingAnchor),
            box.trailingAnchor.constraint(equalTo: trailingAnchor),
            star.trailingAnchor.constraint(equalTo: trailingAnchor),
            star.topAnchor.constraint(equalTo: box.bottomAnchor, constant: 8),
            star.widthAnchor.constraint(equalToConstant: 18),
            star.heightAnchor.constraint(equalToConstant: 18),
            title.leadingAnchor.constraint(equalTo: leadingAnchor),
            title.trailingAnchor.constraint(equalTo: star.leadingAnchor, constant: -6),
            title.topAnchor.constraint(equalTo: box.bottomAnchor, constant: 8),
            title.heightAnchor.constraint(lessThanOrEqualToConstant: 36),
            sub.leadingAnchor.constraint(equalTo: leadingAnchor),
            sub.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            sub.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 2),
            box.heightAnchor.constraint(equalTo: box.widthAnchor, multiplier: TileRowCell.ratio(portrait: portrait)),   // 窓の幅に合わせて伸び縮みする
        ])

        let size = portrait ? CGSize(width: 240, height: 340) : CGSize(width: 640, height: 430)
        Thumbnails.shared.image(for: item.url, size: size) { [weak self] img in
            guard let self else { return }
            self.imageView.image = img ?? NSWorkspace.shared.icon(forFile: self.url.path)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    // 絵や題の部品に押された事を取られないよう、星の所以外はこの枠が受ける
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard frame.contains(point) else { return nil }
        let p = convert(point, from: superview)
        let secondary = NSApp.currentEvent?.type == .rightMouseDown     // 右クリックは星の上でもメニューを出す
        return !secondary && star.frame.insetBy(dx: -4, dy: -4).contains(p) ? star : self
    }

    @objc private func toggleFavorite() { Marks.shared.toggleFavorite(url) }

    // 右クリック: お気に入り・分類・場所
    override func menu(for event: NSEvent) -> NSMenu? {
        let m = NSMenu()
        m.autoenablesItems = false
        func add(_ title: String, _ sel: Selector, to menu: NSMenu, value: String? = nil, on: Bool = false) {
            let i = NSMenuItem(title: title, action: sel, keyEquivalent: "")
            i.target = self
            i.representedObject = value
            i.state = on ? .on : .off
            menu.addItem(i)
        }
        add(Marks.shared.isFavorite(url) ? "お気に入りから外す" : "お気に入りに入れる", #selector(toggleFavorite), to: m)
        let current = Marks.shared.group(url)
        let sub = NSMenu()
        sub.autoenablesItems = false
        for g in Marks.shared.groupNames(near: url) { add(g, #selector(chooseGroup(_:)), to: sub, value: g, on: g == current) }
        if !sub.items.isEmpty { sub.addItem(.separator()) }
        add("新しい分類…", #selector(newGroup), to: sub)
        if current != Marks.ungrouped { add("分類を外す", #selector(clearGroup), to: sub) }
        let groupItem = NSMenuItem(title: "分類", action: nil, keyEquivalent: "")
        groupItem.submenu = sub
        m.addItem(groupItem)
        m.addItem(.separator())
        add("既定のアプリで開く", #selector(openExternally), to: m)
        add("Finder で表示", #selector(revealFile), to: m)
        add("パスをコピー", #selector(copyFilePath), to: m)
        return m
    }

    @objc private func chooseGroup(_ sender: NSMenuItem) { Marks.shared.setGroup(url, sender.representedObject as? String) }
    @objc private func clearGroup() { Marks.shared.setGroup(url, nil) }
    @objc private func openExternally() { NSWorkspace.shared.open(url) }
    @objc private func revealFile() { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    @objc private func copyFilePath() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
    }

    @objc private func newGroup() {
        let a = NSAlert()
        a.messageText = "新しい分類"
        a.informativeText = "この資料を入れる分類の名前"
        a.addButton(withTitle: "追加")
        a.addButton(withTitle: "キャンセル")
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        a.accessoryView = f
        a.window.initialFirstResponder = f
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let name = f.stringValue.trimmingCharacters(in: .whitespaces)
        if !name.isEmpty { Marks.shared.setGroup(url, name) }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }   // 窓が裏でも 1 回で開く

    override func mouseUp(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { return }     // control クリックはメニューの方
        if bounds.contains(convert(event.locationInWindow, from: nil)) { click() }
    }

    // 表の選択に渡さない。control クリックは右クリックと同じ
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control), let m = menu(for: event) {
            NSMenu.popUpContextMenu(m, with: event, for: self)
        }
    }

    // 指を乗せると枠の色で知らせる
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { box.borderColor = .controlAccentColor }
    override func mouseExited(with event: NSEvent) { box.borderColor = .separatorColor }
}

/// 一覧の 1 件: 題（2 行まで）と、日付・場所
final class PageItemCell: NSTableCellView {
    static let titleFont = NSFont.systemFont(ofSize: 14)
    static let textInset: CGFloat = 16 + 16 + 10 + 28   // 左の余白・アイコン・間・右の余白
    let title = NSTextField(wrappingLabelWithString: "")
    let sub = makeLabel("", size: 12, color: .secondaryLabelColor)
    let icon = NSImageView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        title.font = Self.titleFont
        title.maximumNumberOfLines = 2
        title.lineBreakMode = .byWordWrapping
        title.cell?.truncatesLastVisibleLine = true
        title.translatesAutoresizingMaskIntoConstraints = false
        title.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        icon.translatesAutoresizingMaskIntoConstraints = false
        sub.lineBreakMode = .byTruncatingMiddle
        for v in [icon, title, sub] as [NSView] { addSubview(v) }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            icon.topAnchor.constraint(equalTo: topAnchor, constant: 13),
            icon.widthAnchor.constraint(equalToConstant: 16),
            icon.heightAnchor.constraint(equalToConstant: 16),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            title.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -28),
            title.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            sub.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            sub.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -28),
            sub.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 3),
            sub.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// 種類の見出しと右端の「すべて（N）›」。下に線 1 本
final class SectionCell: NSTableCellView {
    let label = makeLabel("", size: 15, weight: .semibold)
    let more = makeLabel("", size: 13, color: .linkColor)

    override init(frame: NSRect) {
        super.init(frame: frame)
        let line = separator()
        for v in [label, more, line] as [NSView] { addSubview(v) }
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            more.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -28),
            more.firstBaselineAnchor.constraint(equalTo: label.firstBaselineAnchor),
            line.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            line.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            line.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// 1 行の文字（月の小見出し・説明・空の時）。line＝上に線 1 本
final class TextRowCell: NSTableCellView {
    let label: NSTextField

    init(size: CGFloat, weight: NSFont.Weight, color: NSColor, line: Bool) {
        label = makeLabel("", size: size, weight: weight, color: color)
        super.init(frame: .zero)
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])
        if line {
            let l = separator()
            addSubview(l)
            NSLayoutConstraint.activate([
                l.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
                l.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
                l.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            ])
        }
    }

    required init?(coder: NSCoder) { fatalError() }
}

import AppKit

/// 押すと「すばやく開く」を出す検索欄の形のボタン
final class LauncherField: NSSearchField {
    var onClick: (() -> Void)?
    override func mouseDown(with event: NSEvent) { onClick?() }
    override var acceptsFirstResponder: Bool { false }
}

/// 一覧の 1 行（名前＋場所と時刻）
final class FileCell: NSTableCellView {
    let name = makeLabel("", size: 13)
    let sub = makeLabel("", size: 11, color: .secondaryLabelColor)
    let icon = NSImageView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        icon.translatesAutoresizingMaskIntoConstraints = false
        sub.lineBreakMode = .byTruncatingMiddle
        for v in [icon, name, sub] as [NSView] { addSubview(v) }
        imageView = icon
        textField = name
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            icon.centerYAnchor.constraint(equalTo: name.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 16),
            icon.heightAnchor.constraint(equalToConstant: 16),
            name.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 7),
            name.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -6),
            name.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            sub.leadingAnchor.constraint(equalTo: name.leadingAnchor),
            sub.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -6),
            sub.topAnchor.constraint(equalTo: name.bottomAnchor, constant: 1),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// 木の 1 行・見出し・「ほか N 件」
final class LineCell: NSTableCellView {
    let label = makeLabel("", size: 13)
    let icon = NSImageView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        icon.translatesAutoresizingMaskIntoConstraints = false
        addSubview(icon)
        addSubview(label)
        imageView = icon
        textField = label
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 16),
            icon.heightAnchor.constraint(equalToConstant: 16),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -6),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// フォルダの木の節（中身は開いた時に読む）
final class Node: NSObject {
    let url: URL
    let name: String
    let isDir: Bool
    var children: [Node]?

    init(url: URL, isDir: Bool) {
        self.url = url
        self.name = url.lastPathComponent.nfc
        self.isDir = isDir
    }

    func load() -> [Node] {
        if let c = children { return c }
        let c = Node.list(url)
        children = c
        return c
    }

    static func list(_ url: URL) -> [Node] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        guard let items = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: []) else { return [] }
        var dirs: [Node] = [], files: [Node] = []
        for u in items {
            let v = try? u.resourceValues(forKeys: Set(keys))
            var isDir = v?.isDirectory ?? false
            if v?.isSymbolicLink == true { isDir = (try? u.resolvingSymlinksInPath().resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false }
            if isDir && Skip.isPackage(u.lastPathComponent) {
                files.append(Node(url: u, isDir: false))   // .app などは 1 個のファイルとして
            } else if isDir {
                if !Skip.dir(u) { dirs.append(Node(url: u, isDir: true)) }
            } else if !Skip.file(u.lastPathComponent) {
                files.append(Node(url: u, isDir: false))
            }
        }
        let cmp: (Node, Node) -> Bool = { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return dirs.sorted(by: cmp) + files.sorted(by: cmp)
    }
}

enum RecentRow {
    case header(String)
    case file(FileEntry)
    case more(dir: String, count: Int)
}

/// 左側: 検索欄・「最近／フォルダ」の切り替え・一覧
final class SidebarViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
    enum Mode: Int { case recent = 0, folders = 1, materials = 2 }

    let index: FileIndex
    var onSelect: ((URL) -> Void)?
    var onQuickOpen: (() -> Void)?
    /// 資料の種類を選んだ（refresh＝中身の更新だけ）。右に一覧を出す
    var onMaterials: ((_ key: String, _ refresh: Bool) -> Void)?
    /// いまのプロジェクトの資料（右の一覧に渡す）
    private(set) var materialSections: [MaterialSection] = []
    private(set) var materialLead = ""

    private let projectPopup = NSPopUpButton(frame: .zero, pullsDown: true)
    private let launcher = LauncherField()
    private let modeControl = NSSegmentedControl(labels: ["最近", "フォルダ", "資料"], trackingMode: .selectOne, target: nil, action: nil)
    private let recentScroll = NSScrollView()
    private let table = NSTableView()
    private let treeScroll = NSScrollView()
    private let outline = NSOutlineView()
    private let materials = MaterialCategories()
    private var rows: [RecentRow] = []
    private var rootNode: Node
    /// いま見ているプロジェクト（見るフォルダ直下のフォルダ名・nil＝すべて）
    private(set) var project: String?
    private var projects: [Project] = []
    private var otherFolders: [String] = []
    private var loadedDirs: [String: Node] = [:]
    private var expandedDirs = Set<String>()
    private var suppress = false
    private var selectedPath: String?
    private static let perDir = 4
    private static let maxRows = 300

    var mode: Mode = Mode(rawValue: defaults.integer(forKey: "sidebarMode")) ?? .recent {
        didSet {
            defaults.set(mode.rawValue, forKey: "sidebarMode")
            applyMode()
        }
    }

    init(index: FileIndex) {
        self.index = index
        rootNode = Node(url: index.root, isDir: true)
        super.init(nibName: nil, bundle: nil)
        (projects, otherFolders) = Projects.load(root: index.root)
        var isDir: ObjCBool = false
        if let p = defaults.string(forKey: "project"), !p.isEmpty,
           FileManager.default.fileExists(atPath: index.root.appendingPathComponent(p).path, isDirectory: &isDir), isDir.boolValue {
            project = p
            rootNode = Node(url: index.root.appendingPathComponent(p), isDir: true)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let v = NSView()
        projectPopup.translatesAutoresizingMaskIntoConstraints = false
        projectPopup.font = .systemFont(ofSize: 13, weight: .semibold)
        projectPopup.menu?.delegate = self
        projectPopup.menu?.autoenablesItems = false
        rebuildProjectMenu()

        launcher.onClick = { [weak self] in self?.onQuickOpen?() }
        launcher.translatesAutoresizingMaskIntoConstraints = false
        updatePlaceholder()

        materials.onSelect = { [weak self] key in self?.onMaterials?(key, false) }

        modeControl.target = self
        modeControl.action = #selector(modeChanged)
        modeControl.translatesAutoresizingMaskIntoConstraints = false

        // 最近
        let c1 = NSTableColumn(identifier: .init("c"))
        table.addTableColumn(c1)
        table.headerView = nil
        table.style = .sourceList
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(tableClicked)
        table.doubleAction = #selector(tableDoubleClicked)
        table.menu = rowMenu()
        recentScroll.documentView = table
        // フォルダ
        let c2 = NSTableColumn(identifier: .init("t"))
        outline.addTableColumn(c2)
        outline.outlineTableColumn = c2
        outline.headerView = nil
        outline.style = .sourceList
        outline.rowHeight = 24
        outline.dataSource = self
        outline.delegate = self
        outline.target = self
        outline.doubleAction = #selector(outlineDoubleClicked)
        outline.menu = rowMenu()
        outline.autosaveName = "PeekTree"
        outline.autosaveExpandedItems = true
        treeScroll.documentView = outline

        let scrolls = [recentScroll, treeScroll, materials.scroll]
        for s in scrolls {
            s.drawsBackground = false
            s.hasVerticalScroller = true
            s.autohidesScrollers = true
            s.translatesAutoresizingMaskIntoConstraints = false
        }
        for x in [projectPopup, launcher, modeControl] + scrolls as [NSView] { v.addSubview(x) }
        let safe = v.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            projectPopup.topAnchor.constraint(equalTo: safe.topAnchor, constant: 8),
            projectPopup.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 10),
            projectPopup.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -10),
            launcher.topAnchor.constraint(equalTo: projectPopup.bottomAnchor, constant: 8),
            launcher.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 10),
            launcher.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -10),
            modeControl.topAnchor.constraint(equalTo: launcher.bottomAnchor, constant: 10),
            modeControl.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 10),
        ])
        for s in scrolls {
            NSLayoutConstraint.activate([
                s.topAnchor.constraint(equalTo: modeControl.bottomAnchor, constant: 8),
                s.leadingAnchor.constraint(equalTo: v.leadingAnchor),
                s.trailingAnchor.constraint(equalTo: v.trailingAnchor),
                s.bottomAnchor.constraint(equalTo: v.bottomAnchor),
            ])
        }
        view = v
        applyMode()
    }

    private func applyMode() {
        guard isViewLoaded else { return }
        modeControl.selectedSegment = mode.rawValue
        recentScroll.isHidden = mode != .recent
        treeScroll.isHidden = mode != .folders
        materials.scroll.isHidden = mode != .materials
        if mode == .folders && rootNode.children == nil { outline.reloadData() }
        if mode == .materials {
            rebuildMaterials()
            onMaterials?(materials.selected, false)   // 右に一覧を出す
        }
        focusList()
    }

    @objc private func modeChanged() { mode = Mode(rawValue: modeControl.selectedSegment) ?? .recent }

    func focusList() {
        let target: NSView = mode == .recent ? table : mode == .folders ? outline : materials.table
        view.window?.makeFirstResponder(target)
    }

    func setRoot(_ url: URL) {
        (projects, otherFolders) = Projects.load(root: url.realFileURL)
        setProject(nil)
    }

    // MARK: プロジェクト

    /// プロジェクトを替える（nil＝すべて）。最近・フォルダ・資料・⌘P がそのプロジェクトだけになる
    func setProject(_ p: String?) {
        project = p
        defaults.set(p ?? "", forKey: "project")
        rootNode = Node(url: p.map { index.root.appendingPathComponent($0) } ?? index.root, isDir: true)
        loadedDirs = [:]
        expandedDirs = []
        outline.reloadData()
        rebuildProjectMenu()
        updatePlaceholder()
        rebuildRecent()
        rebuildMaterials()
        if mode == .materials { onMaterials?(materials.selected, false) }
    }

    /// 見るフォルダの中のパスなら、そのプロジェクト（直下のフォルダ名）
    func projectOf(_ url: URL) -> String? {
        guard let rel = index.relOf(url.path), let first = rel.split(separator: "/").first, rel.contains("/") else { return nil }
        return String(first)
    }

    private func updatePlaceholder() {
        launcher.placeholderString = project.map { "\($0) の中を探す（⌘P）" } ?? "ファイル名で探す（⌘P）"
    }

    /// プルダウンの中身。いちばん上は見出し（いまの名前）。プロジェクトは最近触った順
    private func rebuildProjectMenu() {
        guard let m = projectPopup.menu else { return }
        m.removeAllItems()
        let rootName = index.root.lastPathComponent
        let allTitle = Projects.hasList(root: index.root) ? "すべてのプロジェクト" : rootName
        m.addItem(withTitle: project ?? allTitle, action: nil, keyEquivalent: "")
        var latest: [String: Date] = [:]
        for e in index.recent {
            let top = e.rel.split(separator: "/", maxSplits: 1).first.map(String.init) ?? ""
            if latest[top] == nil { latest[top] = e.mtime }
            if latest.count > projects.count + otherFolders.count { break }
        }
        func add(_ title: String, _ sub: String, _ value: String, to menu: NSMenu) {
            let i = NSMenuItem(title: title, action: #selector(projectChosen(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = value
            i.state = (project ?? "") == value ? .on : .off
            if #available(macOS 14.4, *), !sub.isEmpty { i.subtitle = sub }
            menu.addItem(i)
        }
        add(allTitle, "\(rootName)/ 全体", "", to: m)
        m.addItem(.separator())
        let sorted = projects.sorted { (latest[$0.folder] ?? .distantPast) > (latest[$1.folder] ?? .distantPast) }
        for p in sorted {
            let when = latest[p.folder].map { Fmt.day($0) } ?? ""
            add(p.folder, [p.desc, when].filter { !$0.isEmpty }.joined(separator: " · "), p.folder, to: m)
        }
        if !otherFolders.isEmpty {
            m.addItem(.separator())
            let sub = NSMenu()
            for f in otherFolders { add(f, "", f, to: sub) }
            let i = NSMenuItem(title: "その他のフォルダ", action: nil, keyEquivalent: "")
            i.submenu = sub
            m.addItem(i)
        }
    }

    func openProjectMenu() { projectPopup.performClick(nil) }

    @objc private func projectChosen(_ sender: NSMenuItem) {
        let v = sender.representedObject as? String ?? ""
        setProject(v.isEmpty ? nil : v)
        focusList()
    }

    /// 右の資料の一覧に渡す名前。一覧が無いフォルダで「すべて」の時は、見るフォルダそのもの
    var materialProject: String { project ?? (Projects.hasList(root: index.root) ? "" : index.root.lastPathComponent) }

    private func rebuildMaterials() {
        guard isViewLoaded else { return }
        if project == nil, !Projects.hasList(root: index.root) {
            materialSections = Materials.build(project: Project(folder: "", note: nil, desc: ""), all: [], index: index)
            materialLead = ""
            materials.set(materialSections, hint: "このフォルダの資料は見つかりません")
            return
        }
        guard let p = project else {
            materialSections = []
            materialLead = ""
            materials.set([], hint: "左上でプロジェクトを選ぶと資料が並びます")
            return
        }
        let proj = projects.first { $0.folder == p } ?? Project(folder: p, note: nil, desc: "")
        let names = projects.map(\.folder) + otherFolders
        materialSections = Materials.build(project: proj, all: names, index: index)
        let noteWhen = proj.note.flatMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
        materialLead = [proj.desc, noteWhen.map { "ノート更新 " + Fmt.when($0) } ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        materials.set(materialSections, hint: "このプロジェクトの資料は見つかりません")
    }

    /// 右の「すべて（82）›」から種類を選ぶ
    func selectCategory(_ key: String) { materials.select(key) }

    /// お気に入りや分類が変わった時
    func marksChanged() {
        guard mode == .materials else { return }
        rebuildMaterials()
        onMaterials?(materials.selected, true)
    }

    // MARK: 一覧の作り直し（index が変わった時）

    func indexChanged(_ dirs: Set<String>?) {
        rebuildRecent()
        refreshTree(dirs)
        if mode == .materials {
            rebuildMaterials()
            onMaterials?(materials.selected, true)
        }
    }

    private func rebuildRecent() {
        // 同じフォルダは 4 件まで（残りは「ほか N 件」）。開いたフォルダは全部
        var visible: [FileEntry] = []
        var count: [String: Int] = [:]
        var hidden: [String: Int] = [:]
        let prefix = project.map { $0.lowercased() + "/" }
        for e in index.recent {
            if visible.count >= Self.maxRows { break }
            if let prefix, !e.key.hasPrefix(prefix) { continue }
            let c = count[e.dir, default: 0]
            if c < Self.perDir || expandedDirs.contains(e.dir) {
                visible.append(e)
                count[e.dir] = c + 1
            } else {
                hidden[e.dir, default: 0] += 1
            }
        }
        var out: [RecentRow] = []
        var lastDay = ""
        var seen: [String: Int] = [:]
        for e in visible {
            let day = Fmt.day(e.mtime)
            if day != lastDay { out.append(.header(day)); lastDay = day }
            out.append(.file(e))
            seen[e.dir, default: 0] += 1
            if let h = hidden[e.dir], h > 0, seen[e.dir] == count[e.dir] { out.append(.more(dir: e.dir, count: h)) }
        }
        // 「最近」と ⌘P の対象外のフォルダを選んだ時は、空の理由を出す
        if let p = project, Skip.indexExclude.contains(p) { out = [.header("このフォルダは「最近」と ⌘P の対象外（フォルダで見る）")] }

        // 見ている位置を保つ（いちばん上にいる時は新しい物が見えるように上のまま）
        let vr = table.visibleRect
        let topRow = table.row(at: NSPoint(x: 1, y: vr.minY + 1))
        var anchor: (String, CGFloat)?
        if vr.minY > 1, topRow >= 0, topRow < rows.count, case .file(let e) = rows[topRow] {
            anchor = (e.path, vr.minY - table.rect(ofRow: topRow).minY)
        }
        rows = out
        suppress = true
        table.reloadData()
        if let sel = selectedPath, let i = rowIndex(path: sel) {
            table.selectRowIndexes([i], byExtendingSelection: false)
        } else {
            table.deselectAll(nil)
        }
        suppress = false
        if let (p, off) = anchor, let i = rowIndex(path: p) {
            table.scroll(NSPoint(x: 0, y: table.rect(ofRow: i).minY + off))
        }
    }

    private func rowIndex(path: String) -> Int? {
        rows.firstIndex { if case .file(let e) = $0 { return e.path == path } else { return false } }
    }

    private func refreshTree(_ dirs: Set<String>?) {
        guard rootNode.children != nil else { return }
        let targets: [Node] = dirs == nil ? [rootNode] + Array(loadedDirs.values) : dirs!.compactMap { $0 == rootNode.url.path ? rootNode : loadedDirs[$0] }
        for node in targets {
            guard let old = node.children else { continue }
            let byName = Dictionary(old.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
            let fresh = Node.list(node.url).map { n in byName[n.name].map { $0.isDir == n.isDir ? $0 : n } ?? n }
            guard fresh.map(\.name) != old.map(\.name) else { continue }
            node.children = fresh
            suppress = true
            outline.reloadItem(node === rootNode ? nil : node, reloadChildren: true)
            suppress = false
        }
    }

    // MARK: 選択を合わせる

    /// 外から開いた時（⌘P・open -a）に一覧の側も合わせる
    func reveal(_ url: URL, expand: Bool) {
        let target = url.path.nfc
        selectedPath = target
        if mode == .materials { return }   // 資料は種類だけ並ぶので合わせる物は無い
        if mode == .recent {
            suppress = true
            if let i = rowIndex(path: target) {
                table.selectRowIndexes([i], byExtendingSelection: false)
                table.scrollRowToVisible(i)
            } else {
                table.deselectAll(nil)
            }
            suppress = false
            return
        }
        let rootPath = rootNode.url.path
        guard url.path.hasPrefix(rootPath + "/") else { return }
        var node = rootNode
        var chain: [Node] = []
        for comp in url.path.dropFirst(rootPath.count + 1).split(separator: "/") {
            let c = String(comp).nfc
            guard let next = node.load().first(where: { $0.name == c }) else { break }
            chain.append(next)
            node = next
        }
        for n in chain.dropLast() where n.isDir { remember(n); outline.expandItem(n) }
        guard let last = chain.last else { return }
        if expand && last.isDir { remember(last); outline.expandItem(last) }
        let r = outline.row(forItem: last)
        if r >= 0 {
            suppress = true
            outline.selectRowIndexes([r], byExtendingSelection: false)
            suppress = false
            outline.scrollRowToVisible(r)
        }
    }

    private func remember(_ n: Node) { if n.isDir { loadedDirs[n.url.path] = n } }

    // MARK: 最近（表）

    func numberOfRows(in tableView: NSTableView) -> Int { tableView === table ? rows.count : 0 }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if case .header = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        switch rows[row] {
        case .header: return 26
        case .file: return 42
        case .more: return 26
        }
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if case .file = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .header(let t):
            let c = tableView.makeView(withIdentifier: .init("h"), owner: self) as? LineCell ?? {
                let c = LineCell(); c.identifier = .init("h"); return c
            }()
            c.label.stringValue = t
            c.label.font = .systemFont(ofSize: 11, weight: .semibold)
            c.label.textColor = .secondaryLabelColor
            c.icon.image = nil
            return c
        case .file(let e):
            let c = tableView.makeView(withIdentifier: .init("f"), owner: self) as? FileCell ?? {
                let c = FileCell(); c.identifier = .init("f"); return c
            }()
            c.name.stringValue = e.name
            // プロジェクトを選んでいる時は、その名前を省いた場所
            var dir = e.dir
            if let p = project, dir.hasPrefix(p + "/") { dir = String(dir.dropFirst(p.count + 1)) }
            else if let p = project, dir == p { dir = "" }
            c.sub.stringValue = (dir.isEmpty ? (project ?? index.root.lastPathComponent) : dir) + " · " + Fmt.when(e.mtime)
            c.icon.image = Icons.file(e.name)
            return c
        case .more(let dir, let n):
            let c = tableView.makeView(withIdentifier: .init("m"), owner: self) as? LineCell ?? {
                let c = LineCell(); c.identifier = .init("m"); return c
            }()
            c.label.stringValue = "ほか \(n) 件を表示（\((dir as NSString).lastPathComponent)）"
            c.label.font = .systemFont(ofSize: 12)
            c.label.textColor = .linkColor
            c.icon.image = nil
            return c
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !suppress, (notification.object as? NSTableView) === table else { return }
        let r = table.selectedRow
        guard r >= 0, r < rows.count, case .file(let e) = rows[r] else { return }
        selectedPath = e.path
        onSelect?(e.url)
    }

    @objc private func tableClicked() {
        let r = table.clickedRow
        guard r >= 0, r < rows.count, case .more(let dir, _) = rows[r] else { return }
        expandedDirs.insert(dir)
        rebuildRecent()
    }

    @objc private func tableDoubleClicked() {
        let r = table.clickedRow
        guard r >= 0, r < rows.count, case .file(let e) = rows[r] else { return }
        NSWorkspace.shared.open(e.url)
    }

    // MARK: フォルダ（木）

    private func node(_ item: Any?) -> Node { (item as? Node) ?? rootNode }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        let n = node(item)
        if n === rootNode { remember(n) }
        return n.load().count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any { node(item).load()[index] }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool { node(item).isDir }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        let n = node(item)
        let c = outlineView.makeView(withIdentifier: .init("t"), owner: self) as? LineCell ?? {
            let c = LineCell(); c.identifier = .init("t"); return c
        }()
        c.label.stringValue = n.name
        c.icon.image = n.isDir ? Icons.folder : Icons.file(n.name)
        return c
    }

    func outlineViewItemWillExpand(_ notification: Notification) {
        if let n = notification.userInfo?["NSObject"] as? Node { remember(n) }
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !suppress, let n = outline.item(atRow: outline.selectedRow) as? Node else { return }
        selectedPath = n.url.path.nfc
        onSelect?(n.url)
    }

    @objc private func outlineDoubleClicked() {
        guard let n = outline.item(atRow: outline.clickedRow) as? Node else { return }
        if n.isDir {
            if outline.isItemExpanded(n) { outline.collapseItem(n) } else { outline.expandItem(n) }
        } else {
            NSWorkspace.shared.open(n.url)
        }
    }

    func outlineView(_ outlineView: NSOutlineView, persistentObjectForItem item: Any?) -> Any? { (item as? Node)?.url.path }

    func outlineView(_ outlineView: NSOutlineView, itemForPersistentObject object: Any) -> Any? {
        guard let p = object as? String, p.hasPrefix(rootNode.url.path + "/") else { return nil }
        var n = rootNode
        for comp in p.dropFirst(rootNode.url.path.count + 1).split(separator: "/") {
            let c = String(comp).nfc
            guard let next = n.load().first(where: { $0.name == c && $0.isDir }) else { return nil }
            n = next
        }
        remember(n)
        return n
    }

    // MARK: 右クリック

    private func rowMenu() -> NSMenu {
        let m = NSMenu()
        m.delegate = self
        m.autoenablesItems = false
        m.addItem(withTitle: "既定のアプリで開く", action: #selector(menuOpen), keyEquivalent: "")
        m.addItem(withTitle: "Finder で表示", action: #selector(menuReveal), keyEquivalent: "")
        m.addItem(withTitle: "パスをコピー", action: #selector(menuCopy), keyEquivalent: "")
        for i in m.items { i.target = self }
        return m
    }

    private func clickedURL() -> URL? {
        switch mode {
        case .recent:
            let r = table.clickedRow
            guard r >= 0, r < rows.count, case .file(let e) = rows[r] else { return nil }
            return e.url
        case .folders:
            return (outline.item(atRow: outline.clickedRow) as? Node)?.url
        case .materials:
            return nil
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === projectPopup.menu {
            // 開くたびに README を読み直して、最近触った順に並べ直す
            (projects, otherFolders) = Projects.load(root: index.root)
            rebuildProjectMenu()
            return
        }
        let ok = clickedURL() != nil
        for i in menu.items { i.isEnabled = ok }
    }

    @objc private func menuOpen() { if let u = clickedURL() { NSWorkspace.shared.open(u) } }
    @objc private func menuReveal() { if let u = clickedURL() { NSWorkspace.shared.activateFileViewerSelecting([u]) } }
    @objc private func menuCopy() {
        guard let u = clickedURL() else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(u.path, forType: .string)
    }
}

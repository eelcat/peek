import AppKit

/// 分割ビューの上に ⌘P の小窓を重ねるための入れ物
final class RootViewController: NSViewController {
    let split = NSSplitViewController()

    override func loadView() {
        let v = NSView()
        addChild(split)
        v.fill(split.view)
        view = v
    }
}

final class MainWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate, NSMenuItemValidation {
    let index: FileIndex
    let sidebar: SidebarViewController
    let preview: PreviewViewController
    private let rootVC = RootViewController()
    private var quick: QuickOpenView?

    /// 覚えている「見るフォルダ」。無ければ（初回・フォルダが消えた）選んでもらう。やめたら nil
    static func resolveRoot() -> URL? {
        var isDir: ObjCBool = false
        if let p = defaults.string(forKey: "root"), FileManager.default.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue {
            return URL(fileURLWithPath: p)
        }
        let p = NSOpenPanel()
        p.canChooseFiles = false
        p.canChooseDirectories = true
        p.message = "Peek で見るフォルダを選んでください（プロジェクトのフォルダ、またはプロジェクトが並ぶ親のフォルダ）"
        p.prompt = "このフォルダを見る"
        NSApp.activate()
        guard p.runModal() == .OK, let u = p.url else { return nil }
        defaults.set(u.path, forKey: "root")
        return u
    }

    init(root: URL) {
        let root = root.realFileURL
        index = FileIndex(root: root)
        sidebar = SidebarViewController(index: index)
        preview = PreviewViewController(root: root)

        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800),
                           styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                           backing: .buffered, defer: false)
        win.minSize = NSSize(width: 760, height: 440)
        win.title = "Peek"
        win.toolbarStyle = .unified
        win.isRestorable = false

        let sItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sItem.minimumThickness = 220
        sItem.maximumThickness = 520
        sItem.canCollapse = true
        let pItem = NSSplitViewItem(viewController: preview)
        pItem.minimumThickness = 420
        rootVC.split.addSplitViewItem(sItem)
        rootVC.split.addSplitViewItem(pItem)
        rootVC.split.splitView.autosaveName = "PeekSplit"
        win.contentViewController = rootVC
        win.setContentSize(NSSize(width: 1280, height: 800))
        win.center()
        win.setFrameAutosaveName("PeekMain")

        super.init(window: win)
        win.delegate = self
        let tb = NSToolbar(identifier: "PeekToolbar")
        tb.delegate = self
        tb.displayMode = .iconOnly
        win.toolbar = tb

        sidebar.onSelect = { [weak self] url in self?.selectedInSidebar(url) }
        sidebar.onQuickOpen = { [weak self] in self?.toggleQuickOpen() }
        preview.onRevealFolder = { [weak self] url in self?.revealFolder(url) }
        preview.onOpenLocal = { [weak self] url in self?.open(url) }
        preview.onReturned = { [weak self] url in self?.sidebar.reveal(url, expand: false) }
        // 資料: 左で種類を選ぶ → 右に一覧。右の「すべて（N）›」→ 左の種類を選ぶ
        sidebar.onMaterials = { [weak self] key, refresh in
            guard let self else { return }
            if refresh {
                self.preview.refreshMaterials(lead: self.sidebar.materialLead, sections: self.sidebar.materialSections)
            } else {
                self.preview.showMaterials(project: self.sidebar.materialProject, lead: self.sidebar.materialLead,
                                           sections: self.sidebar.materialSections, key: key)
            }
        }
        preview.onShowCategory = { [weak self] key in self?.sidebar.selectCategory(key) }
        index.onChange = { [weak self] dirs in self?.sidebar.indexChanged(dirs) }
        Thumbnails.shared.root = root
        Marks.shared.rootPath = root.path
        Marks.shared.onChange = { [weak self] in self?.sidebar.marksChanged() }
        index.start()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// 裏の縮小図の窓が残っているとアプリが終わらないので、先に止める
    func windowWillClose(_ notification: Notification) { Thumbnails.shared.shutdown() }

    // MARK: ツールバー（サイドバーの開閉だけ）

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .sidebarTrackingSeparator, .flexibleSpace]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        nil
    }

    // MARK: 開く

    private var history: [String] { defaults.stringArray(forKey: "history") ?? [] }

    private func remember(_ url: URL, history add: Bool) {
        let p = url.path.nfc
        defaults.set(p, forKey: "lastPath")
        guard add else { return }
        var h = history.filter { $0 != p }
        h.insert(p, at: 0)
        defaults.set(Array(h.prefix(50)), forKey: "history")
    }

    private func selectedInSidebar(_ url: URL) {
        preview.show(url)
        remember(url, history: false)
    }

    /// ⌘P・open -a・リンクなど外から開く
    func open(_ url: URL) {
        let url = url.realFileURL   // /tmp などの別名で渡されても、見るフォルダと同じ形にそろえる
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        // 別のプロジェクトのファイルなら、左もそのプロジェクトに替える（一覧で選ばれた状態にするため）
        if let cur = sidebar.project, let p = sidebar.projectOf(url), p != cur { sidebar.setProject(p) }
        if exists && isDir.boolValue {
            revealFolder(url)
            return
        }
        preview.show(url)
        sidebar.reveal(url, expand: false)
        remember(url, history: true)
    }

    func revealFolder(_ url: URL) {
        // パンくずの先頭（見るフォルダ）＝すべて・「myapp」＝そのプロジェクトへ
        if url.standardizedFileURL.path == index.rootPath {
            sidebar.setProject(nil)
        } else if let rel = index.relOf(url.path) {
            let top = String(rel.split(separator: "/").first ?? "")
            var isDir: ObjCBool = false
            let topIsDir = FileManager.default.fileExists(atPath: index.root.appendingPathComponent(top).path, isDirectory: &isDir) && isDir.boolValue
            // 見るフォルダ直下のファイル（CLAUDE.md など）はプロジェクトにしない
            if topIsDir && (!rel.contains("/") || (sidebar.project != nil && sidebar.project != top)) { sidebar.setProject(top) }
        }
        sidebar.mode = .folders
        sidebar.reveal(url, expand: true)
        preview.show(url)
    }

    func restoreLast() {
        // 資料のタブで閉じた時は、続きの一覧を出す
        if sidebar.mode == .materials {
            sidebar.mode = .materials
            return
        }
        // 見るフォルダを替えた後に、前のフォルダのファイルを出さない
        if let p = defaults.string(forKey: "lastPath"), FileManager.default.fileExists(atPath: p), index.relOf(p) != nil {
            let u = URL(fileURLWithPath: p)
            preview.show(u)
            sidebar.reveal(u, expand: false)
        }
        sidebar.focusList()
    }

    // MARK: ⌘P

    func toggleQuickOpen(query: String = "") {
        if let q = quick {
            q.removeFromSuperview()
            quick = nil
            sidebar.focusList()
            return
        }
        let q = QuickOpenView(index: index, history: history, scope: sidebar.project)
        q.onOpen = { [weak self] url in
            self?.toggleQuickOpen()
            self?.open(url)
        }
        q.onClose = { [weak self] in self?.toggleQuickOpen() }
        rootVC.view.fill(q)
        quick = q
        q.begin(query: query)
    }

    // MARK: メニュー

    @objc func quickOpen(_ sender: Any?) { toggleQuickOpen() }

    @objc func openDocument(_ sender: Any?) {
        let p = NSOpenPanel()
        p.canChooseFiles = true
        p.canChooseDirectories = true
        p.directoryURL = index.root
        guard let w = window else { return }
        p.beginSheetModal(for: w) { [weak self] r in
            if r == .OK, let u = p.url { self?.open(u) }
        }
    }

    @objc func chooseRoot(_ sender: Any?) {
        let p = NSOpenPanel()
        p.canChooseFiles = false
        p.canChooseDirectories = true
        p.message = "一覧と ⌘P で見るフォルダを選んでください"
        p.directoryURL = index.root
        guard let w = window else { return }
        p.beginSheetModal(for: w) { [weak self] r in
            guard let self, r == .OK, let u = p.url else { return }
            defaults.set(u.path, forKey: "root")
            self.index.setRoot(u)
            self.sidebar.setRoot(u)
            self.preview.root = u.realFileURL
            Thumbnails.shared.root = self.preview.root
            Marks.shared.rootPath = self.preview.root.path
        }
    }

    @objc func openPrimary(_ sender: Any?) { preview.openPrimary(sender) }
    @objc func printCurrent(_ sender: Any?) { preview.printCurrent(sender) }
    @objc func revealInFinder(_ sender: Any?) { preview.revealInFinder(sender) }
    @objc func copyPath(_ sender: Any?) { preview.copyPath(sender) }
    @objc func findInFile(_ sender: Any?) { preview.find() }
    @objc func toggleSource(_ sender: Any?) { preview.toggleSource() }
    @objc func toggleWrap(_ sender: Any?) { preview.toggleWrap() }
    @objc func zoomIn(_ sender: Any?) { preview.zoom(1) }
    @objc func zoomOut(_ sender: Any?) { preview.zoom(-1) }
    @objc func zoomReset(_ sender: Any?) { preview.zoom(0) }
    @objc func reload(_ sender: Any?) { preview.reload() }
    @objc func showRecent(_ sender: Any?) { sidebar.mode = .recent }
    @objc func showFolders(_ sender: Any?) { sidebar.mode = .folders }
    @objc func showMaterials(_ sender: Any?) { sidebar.mode = .materials }
    @objc func backToList(_ sender: Any?) { preview.backToList(sender) }
    @objc func prevItem(_ sender: Any?) { preview.prevItem(sender) }
    @objc func nextItem(_ sender: Any?) { preview.nextItem(sender) }
    @objc func toggleSidebar(_ sender: Any?) { rootVC.split.toggleSidebar(sender) }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(openPrimary(_:)), #selector(revealInFinder(_:)), #selector(copyPath(_:)), #selector(reload(_:)):
            return preview.current != nil
        case #selector(printCurrent(_:)):
            return preview.canPrint
        case #selector(toggleSource(_:)):
            item.state = preview.showSource ? .on : .off
            return preview.kind?.hasSource == true
        case #selector(toggleWrap(_:)):
            item.state = preview.wrapOn ? .on : .off
            return preview.isCode
        case #selector(findInFile(_:)):
            return preview.isCode
        case #selector(showRecent(_:)):
            item.state = sidebar.mode == .recent ? .on : .off
            return true
        case #selector(showFolders(_:)):
            item.state = sidebar.mode == .folders ? .on : .off
            return true
        case #selector(backToList(_:)):
            return preview.canGoBack
        case #selector(prevItem(_:)):
            return preview.canStep.prev
        case #selector(nextItem(_:)):
            return preview.canStep.next
        case #selector(showMaterials(_:)):
            item.state = sidebar.mode == .materials ? .on : .off
            return true
        default:
            return true
        }
    }
}

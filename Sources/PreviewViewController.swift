import AppKit

/// 右側: 上に場所と操作、真ん中に中身、下端に情報行
final class PreviewViewController: NSViewController {
    var root: URL
    var onRevealFolder: ((URL) -> Void)?
    var onOpenLocal: ((URL) -> Void)?
    private(set) var current: URL?
    private(set) var kind: FileKind?
    private(set) var showSource = false
    private var watcher: FileWatcher?

    private let header = NSStackView()
    private let modeSwitch = NSSegmentedControl(labels: ["表示", "ソース"], trackingMode: .selectOne, target: nil, action: nil)
    private let path = NSPathControl()
    private let pageField = NSTextField()
    private let pageTotal = makeLabel("", size: 13, color: .secondaryLabelColor)
    private let primaryButton = NSButton(title: "", target: nil, action: nil)
    private let printButton = NSButton(title: "印刷", target: nil, action: nil)
    private let finderButton = NSButton(title: "Finder で表示", target: nil, action: nil)
    private let copyButton = NSButton(title: "パスをコピー", target: nil, action: nil)
    private let status = makeLabel("", size: 11, color: .secondaryLabelColor)
    private let content = NSView()
    private var pathBase: URL?
    private var active: NSView?
    // 資料の一覧（右いっぱい）と、そこから開いた時の「‹ 一覧」「前」「次」
    private let pageTitle = makeLabel("", size: 17, weight: .semibold)
    private let filterField = NSSearchField()
    private let groupStrip = GroupStrip()
    private let sortPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private var toolsSignature = ""
    private let backButton = NSButton(title: "", target: nil, action: nil)
    private let prevButton = NSButton(title: "前", target: nil, action: nil)
    private let nextButton = NSButton(title: "次", target: nil, action: nil)
    private let posLabel = makeLabel("", size: 12, color: .secondaryLabelColor)
    /// 一覧から開いている時の並び（nil＝一覧から開いていない）
    private(set) var context: ListContext?
    /// ページの中のリンクで移った時の戻り先（いちばん新しい物が最後）
    private struct LinkOrigin {
        let url: URL
        let title: String
        let context: ListContext?
        let scrollY: Double?
    }
    private var trail: [LinkOrigin] = []
    private var pendingOrigin: LinkOrigin?
    var onReturned: ((URL) -> Void)?
    var canGoBack: Bool { context != nil || !trail.isEmpty }
    private(set) var pageVisible = false
    private var materialsWaiting = false
    var onShowCategory: ((String) -> Void)?
    private var pageProject = ""
    private lazy var page: MaterialsPage = {
        let p = MaterialsPage()
        p.onOpen = { [weak self] c in self?.openFromList(c) }
        p.onShowCategory = { [weak self] k in self?.onShowCategory?(k) }
        return p
    }()

    private lazy var code = CodeViewer()
    private lazy var web: WebViewer = {
        let w = WebViewer()
        w.onOpenLocal = { [weak self] in self?.followLink(to: $0) }
        return w
    }()
    private lazy var pdf: PDFViewer = {
        let p = PDFViewer()
        p.onPage = { [weak self] cur, total in
            self?.pageField.stringValue = "\(cur)"
            self?.pageTotal.stringValue = "/ \(total) 頁"
        }
        return p
    }()
    private lazy var image = ImageViewer()
    private lazy var media = MediaViewer()
    private lazy var ql = QuickLookViewer()
    private lazy var message = MessageViewer()

    init(root: URL) {
        self.root = root
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let v = NSView()
        modeSwitch.target = self
        modeSwitch.action = #selector(modeChanged)
        modeSwitch.selectedSegment = 0

        path.pathStyle = .standard
        path.backgroundColor = .clear
        path.font = .systemFont(ofSize: 13)
        path.target = self
        path.action = #selector(pathClicked)
        path.setContentHuggingPriority(.defaultLow, for: .horizontal)
        path.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        pageField.alignment = .right
        pageField.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        pageField.target = self
        pageField.action = #selector(pageEntered)
        pageField.widthAnchor.constraint(equalToConstant: 44).isActive = true

        for (b, sel) in [(primaryButton, #selector(openPrimary(_:))), (printButton, #selector(printCurrent(_:))), (finderButton, #selector(revealInFinder(_:))), (copyButton, #selector(copyPath(_:)))] {
            b.bezelStyle = .push
            b.target = self
            b.action = sel
            b.setContentHuggingPriority(.required, for: .horizontal)
            b.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        copyButton.bezelStyle = .accessoryBarAction

        backButton.bezelStyle = .accessoryBarAction
        backButton.target = self
        backButton.action = #selector(backToList(_:))
        for (b, sel) in [(prevButton, #selector(prevItem(_:))), (nextButton, #selector(nextItem(_:)))] {
            b.bezelStyle = .push
            b.controlSize = .small
            b.target = self
            b.action = sel
        }
        for b in [backButton, prevButton, nextButton] {
            b.setContentHuggingPriority(.required, for: .horizontal)
            b.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        posLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        posLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        pageTitle.setContentHuggingPriority(.init(2), for: .horizontal)
        filterField.placeholderString = "絞り込む"
        filterField.sendsSearchStringImmediately = true
        filterField.target = self
        filterField.action = #selector(filterChanged)
        // 窓が狭い時は絞り込み欄から縮める（右端からはみ出さない）
        let filterWidth = filterField.widthAnchor.constraint(equalToConstant: 220)
        filterWidth.priority = .defaultHigh
        filterWidth.isActive = true
        filterField.widthAnchor.constraint(greaterThanOrEqualToConstant: 90).isActive = true
        filterField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        groupStrip.onChoose = { [weak self] g in self?.checkGroupPick(g) }
        sortPopup.target = self
        sortPopup.action = #selector(sortChosen)
        sortPopup.setContentHuggingPriority(.required, for: .horizontal)
        sortPopup.setContentCompressionResistancePriority(.init(600), for: .horizontal)   // 必要なら文字を切って縮む

        header.orientation = .horizontal
        header.alignment = .centerY
        header.distribution = .fill   // 場所の欄（一覧の時は題）が伸びて、ボタンは右端に寄る
        path.setContentHuggingPriority(.init(1), for: .horizontal)
        header.spacing = 8
        header.translatesAutoresizingMaskIntoConstraints = false
        header.setViews([backButton, prevButton, nextButton, posLabel, pageTitle, groupStrip, modeSwitch, path, pageField, pageTotal,
                         sortPopup, filterField, primaryButton, printButton, finderButton, copyButton], in: .leading)
        header.setCustomSpacing(4, after: prevButton)
        header.setCustomSpacing(16, after: posLabel)
        header.setCustomSpacing(20, after: pageTitle)
        header.setCustomSpacing(12, after: groupStrip)
        header.setCustomSpacing(16, after: modeSwitch)
        header.setCustomSpacing(16, after: pageTotal)

        let topLine = separator(), bottomLine = separator()
        content.translatesAutoresizingMaskIntoConstraints = false
        for x in [header, topLine, content, bottomLine, status] as [NSView] { v.addSubview(x) }
        let safe = v.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: safe.topAnchor, constant: 4),
            header.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 16),
            header.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -16),
            header.heightAnchor.constraint(equalToConstant: 40),
            topLine.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 4),
            topLine.leadingAnchor.constraint(equalTo: v.leadingAnchor),
            topLine.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            content.topAnchor.constraint(equalTo: topLine.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: v.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            bottomLine.topAnchor.constraint(equalTo: content.bottomAnchor),
            bottomLine.leadingAnchor.constraint(equalTo: v.leadingAnchor),
            bottomLine.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            status.topAnchor.constraint(equalTo: bottomLine.bottomAnchor, constant: 5),
            status.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 16),
            status.trailingAnchor.constraint(lessThanOrEqualTo: v.trailingAnchor, constant: -16),
            status.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -6),
        ])
        view = v
        showEmpty()
    }

    // MARK: 表示

    func showEmpty() {
        stopCurrent()
        current = nil
        kind = nil
        context = nil
        trail = []
        pageVisible = false
        activate(message)
        message.set("左の一覧からファイルを選ぶか、⌘P で探してください")
        updateHeader(nil)
        status.stringValue = ""
    }

    /// 外から開く（一覧・⌘P・リンク）。資料の一覧から開いた並びは忘れる（読み直しの時は保つ）
    func show(_ url: URL, keepPosition: Bool = false) {
        if !keepPosition {
            context = nil
            // リンクで移った時だけ戻り先を積む。左の一覧や ⌘P で開いたら戻り先は忘れる
            if let o = pendingOrigin { trail.append(o) } else { trail = [] }
            pendingOrigin = nil
        }
        display(url, keepPosition: keepPosition)
    }

    /// ページの中のリンク: 今のページ・並び・読んでいた位置を覚えてから開く
    private func followLink(to target: URL) {
        guard let from = current else { onOpenLocal?(target); return }
        let name = web.web.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // 「作業の一覧（未対応・2026-01-01）」のような題の括弧の中は戻るボタンには要らない
        let short = name.components(separatedBy: "（")[0]
        let full = short.isEmpty ? from.lastPathComponent.nfc : short
        let title = full.count > 18 ? String(full.prefix(18)) + "…" : full
        let list = context
        web.currentScrollY { [weak self] y in
            guard let self, self.current == from else { return }
            self.pendingOrigin = LinkOrigin(url: from, title: title, context: list, scrollY: y)
            self.onOpenLocal?(target)
            self.pendingOrigin = nil
        }
    }

    // MARK: 資料の一覧

    /// 資料の種類を右いっぱいに出す（key: overview・decisions…）
    func showMaterials(project: String, lead: String, sections: [MaterialSection], key: String) {
        stopCurrent()
        current = nil
        kind = nil
        context = nil
        trail = []
        materialsWaiting = sections.isEmpty
        let projectChanged = project != pageProject
        pageProject = project
        guard !sections.isEmpty else {
            // プロジェクトを選んでいない・資料が無い（起動直後で一覧の読み込み前も）時は一言だけ
            pageVisible = false
            activate(message)
            message.set(project.isEmpty ? "左上でプロジェクトを選ぶと資料が並びます" : "\(project) の資料は見つかりません",
                        project.isEmpty ? "ノート・決めたこと・調べたこと・図や見本・PDF"
                            : "README・図や見本（" + Places.figureSuffixes.map { "*" + $0 }.joined(separator: "・") + "）・PDF が無い")
            updateHeader(nil)
            status.stringValue = ""
            return
        }
        pageVisible = true
        pageProject = project
        let keyChanged = key != page.key
        page.set(lead: lead, sections: sections, key: key)
        if keyChanged { filterField.stringValue = "" }
        if projectChanged {
            // 別のプロジェクトに前の絞り込みを持ち越さない
            filterField.stringValue = ""
            page.setFilter("")
            page.setGroupFilter(nil)
        }
        activate(page)
        updatePageHeader()
    }

    /// 分類を選ぶ（帯のボタンと、確認用の PEEK_CHECK_GROUPPICK から）
    func checkGroupPick(_ g: String?) {
        page.setGroupFilter(g)
        updateTools()
    }

    func checkFilter(_ s: String) {
        filterField.stringValue = s
        filterChanged()
    }

    /// 中身が変わった時（一覧を出している時だけ・絞り込みと位置は保つ）
    func refreshMaterials(lead: String, sections: [MaterialSection]) {
        // 一覧の読み込みを待っていた（起動直後）なら、ここで出す
        if materialsWaiting && current == nil && !sections.isEmpty && !pageProject.isEmpty {
            showMaterials(project: pageProject, lead: lead, sections: sections, key: page.key)
            return
        }
        // 一覧から開いて読んでいる間も中身は直しておく（戻った時に古くない）
        guard pageVisible || context != nil || trail.contains(where: { $0.context != nil }), !sections.isEmpty else { return }
        page.set(lead: lead, sections: sections, key: page.key)
        if pageVisible { updatePageHeader() }
    }

    private func updatePageHeader() {
        for v in header.views { v.isHidden = true }
        pageTitle.isHidden = false
        filterField.isHidden = page.key == "overview"
        groupStrip.isHidden = !page.hasTools
        // 分類の帯がある時は題を伸ばさず、帯が空きを使う
        pageTitle.setContentHuggingPriority(page.hasTools ? .init(700) : .init(2), for: .horizontal)
        pageTitle.setContentCompressionResistancePriority(page.hasTools ? .init(700) : .defaultLow, for: .horizontal)
        sortPopup.isHidden = !page.hasTools
        if page.hasTools { updateTools() }
        let t = NSMutableAttributedString(string: page.key == "overview" ? "\(pageProject) の資料" : page.title,
                                          attributes: [.font: NSFont.systemFont(ofSize: 17, weight: .semibold), .foregroundColor: NSColor.labelColor])
        if let n = page.count {
            t.append(NSAttributedString(string: "　\(n) 件", attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.secondaryLabelColor]))
        }
        pageTitle.attributedStringValue = t
        view.window?.title = "\(pageProject) の資料"
        view.window?.subtitle = page.key == "overview" ? "" : page.title
        status.stringValue = ""
    }

    @objc private func filterChanged() { page.setFilter(filterField.stringValue) }

    /// 分類と並びのプルダウンを今の中身に合わせる
    private func updateTools() {
        // 中身が同じなら触らない（ほかの作業でファイルが変わるたびに、開いているプルダウンを空にしない）
        let sig = "\(page.key)|\(page.sort.rawValue)|\(page.groupFilter ?? "")|" + page.groupCounts.map { "\($0.name)=\($0.count)" }.joined(separator: ",")
        guard sig != toolsSignature else { return }
        toolsSignature = sig
        let counts = page.groupCounts
        groupStrip.set(items: [GroupStrip.Item(name: nil, title: "すべて \(counts.reduce(0) { $0 + $1.count })")]
                              + counts.map { GroupStrip.Item(name: $0.name, title: "\($0.name) \($0.count)") },
                       selected: page.groupFilter)
        sortPopup.removeAllItems()
        for s in MaterialsPage.Sort.allCases {
            sortPopup.addItem(withTitle: s.label)
            sortPopup.lastItem?.representedObject = s.rawValue
        }
        sortPopup.selectItem(withTitle: page.sort.label)
    }

    @objc private func sortChosen() {
        if let raw = sortPopup.selectedItem?.representedObject as? String, let s = MaterialsPage.Sort(rawValue: raw) { page.setSort(s) }
    }

    private func openFromList(_ c: ListContext) {
        context = c
        trail = []
        pageVisible = false
        display(c.current.url, keepPosition: false)
    }

    /// 「‹ 元のページ」: リンクで移って来たなら元のページへ（読んでいた位置のまま）
    /// 「‹ 決めたこと」: 一覧へ戻る（前に見ていた位置・絞り込みのまま、開いていた物を選んだ状態で）
    @objc func backToList(_ sender: Any?) {
        if let o = trail.popLast() {
            context = o.context
            display(o.url, keepPosition: false, scrollTo: o.scrollY)
            onReturned?(o.url)
            return
        }
        guard let c = context else { return }
        stopCurrent()
        current = nil
        kind = nil
        context = nil
        pageVisible = true
        activate(page)
        updatePageHeader()
        page.select(url: c.current.url)
        page.focus()
    }

    func checkFollowFirstLink() {
        web.web.evaluateJavaScript("window.scrollTo(0, 120); document.querySelector('a[href]').click()")
    }
    func checkPressBack() { backButton.performClick(nil) }
    func checkOpen(_ n: Int) { if pageVisible { page.checkOpen(n) } }
    func checkClickFirstTile() { if pageVisible { page.checkClickFirstTile() } }
    func checkStarFirstTile() { if pageVisible { page.checkStarFirstTile() } }
    func checkMenuFirstTile() { if pageVisible { page.checkMenuFirstTile() } }
    func checkGroupActions() { if pageVisible { page.checkGroupActions() } }

    @objc func prevItem(_ sender: Any?) { step(-1) }
    @objc func nextItem(_ sender: Any?) { step(1) }

    private func step(_ d: Int) {
        guard var c = context, c.index + d >= 0, c.index + d < c.items.count else { return }
        c.index += d
        context = c
        display(c.current.url, keepPosition: false)
    }

    var canStep: (prev: Bool, next: Bool) {
        guard let c = context else { return (false, false) }
        return (c.index > 0, c.index < c.items.count - 1)
    }

    private func display(_ url: URL, keepPosition: Bool, scrollTo: Double? = nil) {
        pageVisible = false
        materialsWaiting = false
        let isNew = url != current
        if isNew {
            stopCurrent()
            showSource = false
        }
        current = url
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            // 書き終わる前に開いた時のため、現れたら表示する
            if watcher == nil { watcher = FileWatcher(path: url.path) { [weak self] in self?.reloadFromDisk() } }
            kind = nil
            activate(message)
            message.set("ファイルが見つかりません", url.path)
            updateHeader(url)
            status.stringValue = ""
            return
        }
        if isDir.boolValue {
            kind = nil
            let n = (try? FileManager.default.contentsOfDirectory(atPath: url.path).filter { !$0.hasPrefix(".") }.count) ?? 0
            activate(message)
            message.set(url.lastPathComponent.nfc, "フォルダ · \(n) 項目")
            updateHeader(url)
            status.stringValue = "フォルダ"
            return
        }
        if watcher == nil { watcher = FileWatcher(path: url.path) { [weak self] in self?.reloadFromDisk() } }

        var k = Kinds.of(url)
        var info = [Kinds.label(url)]
        var text: TextResult?
        if k == .code {
            let r = TextLoader.load(url)
            if r.binary { k = .quicklook } else { text = r }
        }
        kind = k
        updateHeader(url)

        switch k {
        case .html where !showSource, .svg where !showSource:
            activate(web)
            web.load(file: url, readRoot: readRoot(for: url), markdown: false, keepScroll: keepPosition, scrollTo: scrollTo)
        case .markdown where !showSource:
            activate(web)
            web.load(file: url, readRoot: readRoot(for: url), markdown: true, keepScroll: keepPosition, scrollTo: scrollTo)
        case .pdf:
            activate(pdf)
            if let n = pdf.load(url, keepPage: keepPosition) { info.append("\(n) 頁") } else { fallback(url, "PDF を開けませんでした") }
        case .image:
            activate(image)
            if let px = image.load(url, keepZoom: keepPosition) { info.append("\(px.0)×\(px.1)") } else { activate(ql); ql.load(url) }
        case .media:
            activate(media)
            media.load(url)
        case .quicklook:
            activate(ql)
            ql.load(url)
        default:
            let r = text ?? TextLoader.load(url)
            activate(code)
            let ext = url.pathExtension.lowercased()
            code.wrap = Kinds.prose.contains(ext) || defaults.bool(forKey: "wrap")
            code.show(text: r.text, spec: Highlighter.spec(for: url), keepScroll: keepPosition)
            info.append("\(r.lines) 行")
            if r.sjis { info.append("Shift_JIS") }
            if r.truncated { info.append("先頭 8MB だけ表示") }
        }

        printButton.isHidden = !canPrint   // 中身を切り替えた後で決める（updateHeader の時点は前の中身）

        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        info.append(Fmt.size((attrs?[.size] as? NSNumber)?.intValue ?? 0))
        if let m = attrs?[.modificationDate] as? Date { info.append("更新 " + Fmt.when(m)) }
        status.stringValue = info.joined(separator: " · ")
    }

    private func fallback(_ url: URL, _ msg: String) {
        activate(message)
        message.set(msg, url.path)
    }

    private func reloadFromDisk() {
        guard let url = current else { return }
        show(url, keepPosition: true)
    }

    private func stopCurrent() {
        watcher?.cancel()
        watcher = nil
        if active === media { media.stop() }
        if active === ql { ql.stop() }
    }

    private func activate(_ v: NSView) {
        guard active !== v else { return }
        if active === media { media.stop() }
        if active === ql { ql.stop() }
        active?.removeFromSuperview()
        content.fill(v)
        active = v
    }

    /// ページから読ませてよいフォルダ: 見るフォルダの中ならそこ全体、外ならファイルの親
    private func readRoot(for url: URL) -> URL {
        let r = root.path.hasSuffix("/") ? root.path : root.path + "/"
        return url.path.hasPrefix(r) ? root : url.deletingLastPathComponent()
    }

    // MARK: 上の行

    private func updateHeader(_ url: URL?) {
        guard let url else {
            for v in header.views { v.isHidden = true }
            view.window?.title = "Peek"
            view.window?.subtitle = ""
            return
        }
        let k = kind
        pageTitle.isHidden = true
        filterField.isHidden = true
        groupStrip.isHidden = true
        sortPopup.isHidden = true
        // 資料の一覧から開いた時だけ「‹ 決めたこと」「前」「次」「2 / 82」。リンクで移って来た時は「‹ 元のページ」だけ
        let c = context
        let origin = trail.last
        backButton.isHidden = c == nil && origin == nil
        for v in [prevButton, nextButton, posLabel] as [NSView] { v.isHidden = c == nil }
        if let c {
            backButton.title = "‹ " + c.title
            prevButton.isEnabled = c.index > 0
            nextButton.isEnabled = c.index < c.items.count - 1
            posLabel.stringValue = "\(c.index + 1) / \(c.items.count)"
        }
        if let origin { backButton.title = "‹ " + origin.title }
        modeSwitch.isHidden = !(k?.hasSource ?? false)
        modeSwitch.selectedSegment = showSource ? 1 : 0
        pageField.isHidden = k != .pdf
        pageTotal.isHidden = k != .pdf
        path.isHidden = false
        finderButton.isHidden = false
        copyButton.isHidden = false
        copyButton.title = "パスをコピー"

        switch k {
        case .code?, .markdown?:
            primaryButton.title = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.VSCode") != nil ? "VS Code で開く" : "既定のアプリで開く"
        case .html?, .svg?: primaryButton.title = "ブラウザで開く"
        case .pdf?, .image?: primaryButton.title = "プレビューで開く"
        case nil: primaryButton.title = ""
        default: primaryButton.title = "既定のアプリで開く"
        }
        primaryButton.isHidden = k == nil
        printButton.isHidden = !canPrint

        // パンくず: 見るフォルダの中ならそこからの相対、外ならホームから
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let top = [root, home].first { url.path.hasPrefix($0.path.hasSuffix("/") ? $0.path : $0.path + "/") }
        let comps: [String]
        if let top {
            // 先頭は見るフォルダかホームの名前。押すとそこを開く
            pathBase = top.deletingLastPathComponent()
            comps = [top.lastPathComponent] + url.path.dropFirst(top.path.count).split(separator: "/").map(String.init)
        } else {
            pathBase = URL(fileURLWithPath: "/")
            comps = url.path.split(separator: "/").map(String.init)
        }
        path.pathItems = comps.map { c in
            let item = NSPathControlItem()
            item.title = c.nfc
            return item
        }
        view.window?.title = url.lastPathComponent.nfc
        view.window?.subtitle = comps.dropLast().joined(separator: " › ")
    }

    @objc private func pathClicked() {
        guard let item = path.clickedPathItem, let idx = path.pathItems.firstIndex(of: item), let base = pathBase else { return }
        var url = base
        for c in path.pathItems[0...idx] { url.appendPathComponent(c.title) }
        onRevealFolder?(url)
    }

    @objc private func pageEntered() {
        if let n = Int(pageField.stringValue) { pdf.go(page: n) }
    }

    @objc private func modeChanged() {
        if (modeSwitch.selectedSegment == 1) != showSource { toggleSource() }
    }

    // MARK: 操作（メニューからも呼ばれる）

    func toggleSource() {
        guard let url = current, kind?.hasSource == true else { return }
        showSource.toggle()
        display(url, keepPosition: false)   // 一覧から開いた並びは保つ
    }

    func toggleWrap() {
        guard active === code else { return }
        code.wrap.toggle()
        // 文章（md・txt）はいつも折り返すので、コードの設定としては覚えない
        let prose = current.map { Kinds.prose.contains($0.pathExtension.lowercased()) } ?? false
        if !prose { defaults.set(code.wrap, forKey: "wrap") }
    }

    var wrapOn: Bool { active === code && code.wrap }
    var isCode: Bool { active === code }

    func zoom(_ step: Int) {
        if active === code { code.zoom(step) }
        else if active === web { web.zoom(step) }
        else if active === pdf { pdf.zoom(step) }
        else if active === image { image.zoom(step) }
    }

    func find() {
        if active === code { code.showFind() } else { NSSound.beep() }
    }

    func reload() {
        if let url = current { show(url, keepPosition: true) }
    }

    @objc func openPrimary(_ sender: Any?) {
        guard let url = current else { return }
        let ws = NSWorkspace.shared
        var app: URL?
        switch kind {
        case .code?, .markdown?: app = ws.urlForApplication(withBundleIdentifier: "com.microsoft.VSCode")
        case .html?, .svg?: app = URL(string: "https://example.com").flatMap { ws.urlForApplication(toOpen: $0) }
        case .pdf?, .image?: app = ws.urlForApplication(withBundleIdentifier: "com.apple.Preview")
        default: break
        }
        guard let app else { ws.open(url); return }
        ws.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { _, err in
            if err != nil { DispatchQueue.main.async { ws.open(url) } }
        }
    }

    // MARK: 印刷

    /// いま見えている中身をそのまま印刷できるか（動画・クイックルック・フォルダは不可）
    var canPrint: Bool {
        guard current != nil, !pageVisible else { return false }
        return active === pdf || active === web || active === image || active === code
    }

    /// 印刷の窓を出す。PDF は頁のまま、HTML・Markdown は見えている通り、画像は紙に収め、コードは白地で
    @objc func printCurrent(_ sender: Any?) {
        guard canPrint, let window = view.window, let url = current else { return }
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.jobDisposition = .spool
        if active === pdf {
            pdf.pdf.print(with: info, autoRotate: true)
            return
        }
        let op: NSPrintOperation
        if active === web {
            info.horizontalPagination = .fit
            info.verticalPagination = .automatic
            info.isVerticallyCentered = false
            op = web.web.printOperation(with: info)
            op.view?.frame = web.web.bounds   // これが無いと白紙になる
        } else if active === image {
            guard let img = NSImage(contentsOf: url), img.size.width > 0, img.size.height > 0 else { return }
            if img.size.width > img.size.height { info.orientation = .landscape }
            info.horizontalPagination = .fit
            info.verticalPagination = .fit
            info.isHorizontallyCentered = true
            info.isVerticallyCentered = true
            let v = NSImageView(frame: NSRect(origin: .zero, size: img.size))
            v.image = img
            v.imageScaling = .scaleAxesIndependently
            op = NSPrintOperation(view: v, printInfo: info)
        } else {
            // 画面がダークでも紙は白地に濃い字。行は紙の幅で折り返す
            info.horizontalPagination = .fit
            info.verticalPagination = .automatic
            info.isVerticallyCentered = false
            let width = info.paperSize.width - info.leftMargin - info.rightMargin
            let t = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 100))
            t.appearance = NSAppearance(named: .aqua)
            t.drawsBackground = false
            t.isVerticallyResizable = true
            t.textContainer?.widthTracksTextView = true
            if let src = code.textView.textStorage { t.textStorage?.setAttributedString(src) }
            t.sizeToFit()
            op = NSPrintOperation(view: t, printInfo: info)
        }
        op.jobTitle = url.lastPathComponent.nfc
        op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }

    @objc func revealInFinder(_ sender: Any?) {
        guard let url = current else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc func copyPath(_ sender: Any?) {
        guard let url = current else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
        copyButton.title = "コピーしました"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.copyButton.title = "パスをコピー" }
    }
}

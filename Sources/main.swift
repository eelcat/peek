import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: MainWindowController?
    private var pending: [URL] = []

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.build()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let root = MainWindowController.resolveRoot() else { NSApp.terminate(nil); return }
        let c = MainWindowController(root: root)
        controller = c
        c.showWindow(nil)
        // 直接起動した時の引数（ファイルのパス）も受ける
        // 「-root <フォルダ>」のような設定の指定（その回だけ効く）は、値をファイルとして開かない
        let raw = Array(CommandLine.arguments.dropFirst())
        let args = raw.indices.filter { !raw[$0].hasPrefix("-") && !($0 > 0 && raw[$0 - 1].hasPrefix("-")) && FileManager.default.fileExists(atPath: raw[$0]) }
            .map { raw[$0] }
        pending += args.map { URL(fileURLWithPath: $0) }
        if let u = pending.last { c.open(u) } else { c.restoreLast() }
        pending.removeAll()
        NSApp.activate()
        // 画面の確認用（キー操作を送らずに見た目を撮るため）
        let env = ProcessInfo.processInfo.environment
        if env["PEEK_CHECK_DARK"] != nil { NSApp.appearance = NSAppearance(named: .darkAqua) }
        if let k = env["PEEK_CHECK_CATEGORY"] {
            // 一覧の読み込みが遅い時は PEEK_CHECK_CATEGORY_WAIT（秒）で待つ
            let wait = env["PEEK_CHECK_CATEGORY_WAIT"].flatMap(Double.init) ?? 1.5
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { c.sidebar.selectCategory(k) }
        }
        if let n = env["PEEK_CHECK_OPEN"].flatMap(Int.init) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { c.preview.checkOpen(n) }
        }
        if env["PEEK_CHECK_STAR"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { c.preview.checkStarFirstTile() }
        }
        if let s = env["PEEK_CHECK_FILTER"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { c.preview.checkFilter(s) }
        }
        if let g = env["PEEK_CHECK_GROUPPICK"] {
            let wait = (env["PEEK_CHECK_CATEGORY_WAIT"].flatMap(Double.init) ?? 1.5) + 1
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { c.preview.checkGroupPick(g) }
        }
        if env["PEEK_CHECK_NARROW"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { c.window?.setContentSize(NSSize(width: 760, height: 560)) }
        }
        if env["PEEK_CHECK_GROUP"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { c.preview.checkGroupActions() }
        }
        if env["PEEK_CHECK_TILEMENU"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { c.preview.checkMenuFirstTile() }
        }
        if env["PEEK_CHECK_TILE"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { c.preview.checkClickFirstTile() }
        }
        if let s = env["PEEK_CHECK_LINK"].flatMap(Double.init) {
            DispatchQueue.main.asyncAfter(deadline: .now() + s) { c.preview.checkFollowFirstLink() }
        }
        if let s = env["PEEK_CHECK_BACK"].flatMap(Double.init) {
            DispatchQueue.main.asyncAfter(deadline: .now() + s) { c.preview.checkPressBack() }
        }
        if let s = env["PEEK_CHECK_CLOSE"].flatMap(Double.init) {
            DispatchQueue.main.asyncAfter(deadline: .now() + s) { c.window?.performClose(nil) }
        }
        if let s = env["PEEK_CHECK_PRINT"].flatMap(Double.init) {
            DispatchQueue.main.asyncAfter(deadline: .now() + s) { c.printCurrent(nil) }
        }
        if env["PEEK_CHECK_MENU"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { c.sidebar.openProjectMenu() }
        }
        if let q = env["PEEK_CHECK_QUICK"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { c.toggleQuickOpen(query: q) }   // 一覧を読み終えてから
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.last else { return }
        if let c = controller {
            c.open(url)
            c.window?.makeKeyAndOrderFront(nil)
        } else {
            pending.append(url)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    private static let repo = "https://github.com/eelcat/peek"
    @objc func openHelp(_ sender: Any?) { URL(string: AppDelegate.repo + "#readme").map { _ = NSWorkspace.shared.open($0) } }
    @objc func reportIssue(_ sender: Any?) { URL(string: AppDelegate.repo + "/issues/new/choose").map { _ = NSWorkspace.shared.open($0) } }

    func applicationDidBecomeActive(_ notification: Notification) {
        controller?.index.rescanIfStale()
        Marks.shared.reloadIfChanged()
    }
}

enum MainMenu {
    private static func item(_ title: String, _ action: Selector?, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command, tag: Int = 0) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.keyEquivalentModifierMask = mods
        i.tag = tag
        return i
    }

    static func build() -> NSMenu {
        let main = NSMenu()
        func sub(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
            let m = NSMenu(title: title)
            items.forEach { m.addItem($0) }
            let top = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            top.submenu = m
            main.addItem(top)
            return m
        }
        let zoomInAlt = item("拡大", #selector(MainWindowController.zoomIn(_:)), "=")
        zoomInAlt.isHidden = true
        zoomInAlt.allowsKeyEquivalentWhenHidden = true

        _ = sub("Peek", [
            item("Peek について", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            .separator(),
            item("見るフォルダを選ぶ…", #selector(MainWindowController.chooseRoot(_:))),
            .separator(),
            item("Peek を隠す", #selector(NSApplication.hide(_:)), "h"),
            item("ほかを隠す", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            .separator(),
            item("Peek を終了", #selector(NSApplication.terminate(_:)), "q"),
        ])
        _ = sub("ファイル", [
            item("開く…", #selector(MainWindowController.openDocument(_:)), "o"),
            item("すばやく開く", #selector(MainWindowController.quickOpen(_:)), "p"),
            .separator(),
            item("外のアプリで開く", #selector(MainWindowController.openPrimary(_:)), "e"),
            item("Finder で表示", #selector(MainWindowController.revealInFinder(_:)), "r", [.command, .shift]),
            item("パスをコピー", #selector(MainWindowController.copyPath(_:)), "c", [.command, .option]),
            .separator(),
            item("印刷…", #selector(MainWindowController.printCurrent(_:)), "p", [.command, .shift]),
            .separator(),
            item("閉じる", #selector(NSWindow.performClose(_:)), "w"),
        ])
        _ = sub("編集", [
            item("コピー", #selector(NSText.copy(_:)), "c"),
            item("すべてを選択", #selector(NSText.selectAll(_:)), "a"),
            .separator(),
            item("検索…", #selector(MainWindowController.findInFile(_:)), "f"),
            item("次を検索", #selector(NSResponder.performTextFinderAction(_:)), "g", tag: NSTextFinder.Action.nextMatch.rawValue),
            item("前を検索", #selector(NSResponder.performTextFinderAction(_:)), "g", [.command, .shift], tag: NSTextFinder.Action.previousMatch.rawValue),
        ])
        _ = sub("表示", [
            item("最近", #selector(MainWindowController.showRecent(_:)), "1"),
            item("フォルダ", #selector(MainWindowController.showFolders(_:)), "2"),
            item("資料", #selector(MainWindowController.showMaterials(_:)), "3"),
            item("戻る", #selector(MainWindowController.backToList(_:)), "["),
            item("前の資料", #selector(MainWindowController.prevItem(_:)), "\u{F700}"),   // ⌘↑
            item("次の資料", #selector(MainWindowController.nextItem(_:)), "\u{F701}"),   // ⌘↓
            item("サイドバーの表示を切り替え", #selector(MainWindowController.toggleSidebar(_:)), "s", [.command, .control]),
            .separator(),
            item("表示 / ソース", #selector(MainWindowController.toggleSource(_:)), "u"),
            item("折り返し", #selector(MainWindowController.toggleWrap(_:)), "z", [.option]),
            .separator(),
            item("拡大", #selector(MainWindowController.zoomIn(_:)), "+"),
            zoomInAlt,
            item("縮小", #selector(MainWindowController.zoomOut(_:)), "-"),
            item("元の大きさ", #selector(MainWindowController.zoomReset(_:)), "0"),
            .separator(),
            item("読み直す", #selector(MainWindowController.reload(_:)), "r"),
        ])
        let win = sub("ウィンドウ", [
            item("しまう", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("拡大／縮小", #selector(NSWindow.performZoom(_:))),
        ])
        NSApp.windowsMenu = win
        NSApp.helpMenu = sub("ヘルプ", [
            item("Peek の使い方（GitHub）", #selector(AppDelegate.openHelp(_:))),
            item("不具合を報告…", #selector(AppDelegate.reportIssue(_:))),
        ])
        return main
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()

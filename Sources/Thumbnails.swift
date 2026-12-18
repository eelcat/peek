import AppKit
import WebKit
import QuickLookThumbnailing

/// 資料の縮小図。PDF などは macOS のクイックルックで作る（速い）。
/// HTML はクイックルックだと JS が動かず文字化けもするので、裏の WebView で実際に描いて撮り、ファイルに残す（同じ日時の間は作り直さない）。
final class Thumbnails: NSObject {
    static let shared = Thumbnails()

    private let memory = NSCache<NSString, NSImage>()
    private let dir: URL
    private var pending: [String: Job] = [:]
    private var order: [String] = []        // 後から頼まれた物（いま見えている物）を先に作る
    private var runningKey: String?
    private var runningJob: Job?
    private var stopped = false
    private let snapshotter = HTMLSnapshotter()
    var root: URL?

    private struct Job {
        let url: URL
        var done: [(NSImage?) -> Void]
    }

    private override init() {
        memory.countLimit = 300
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        dir = caches.appendingPathComponent((Bundle.main.bundleIdentifier ?? "io.github.eelcat.peek") + "/thumbs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        super.init()
        pruneOld()
    }

    /// 更新のたびに名前が変わるので、古い物は片付ける（要るなら作り直されるだけ）
    private func pruneOld() {
        let dir = self.dir
        DispatchQueue.global(qos: .utility).async {
            let limit = Date().addingTimeInterval(-45 * 86_400)
            let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            for f in files where ((try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? limit) < limit {
                try? FileManager.default.removeItem(at: f)
            }
        }
    }

    /// パスと更新日時から決まる名前（String.hashValue は起動ごとに変わるので使わない）
    private static func key(_ url: URL, _ mtime: Date) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in "\(url.path)|\(mtime.timeIntervalSince1970)".utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return String(h, radix: 16)
    }

    /// 出来たら main で呼ぶ。作れなければ nil
    func image(for url: URL, size: CGSize, done: @escaping (NSImage?) -> Void) {
        let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        let k = Thumbnails.key(url, mtime)
        if let m = memory.object(forKey: k as NSString) { done(m); return }
        let ext = url.pathExtension.lowercased()
        if ext == "html" || ext == "htm" {
            let file = dir.appendingPathComponent(k + ".png")
            if let img = NSImage(contentsOf: file) {
                memory.setObject(img, forKey: k as NSString)
                done(img)
                return
            }
            enqueue(k, url, done)
            return
        }
        let req = QLThumbnailGenerator.Request(fileAt: url, size: size, scale: 2, representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: req) { [weak self] rep, _ in
            DispatchQueue.main.async {
                guard let rep else { done(nil); return }
                self?.memory.setObject(rep.nsImage, forKey: k as NSString)
                done(rep.nsImage)
            }
        }
    }

    /// 同じ物は 1 回だけ作る（頼まれ直したら順番だけ前へ）
    private func enqueue(_ k: String, _ url: URL, _ done: @escaping (NSImage?) -> Void) {
        guard !stopped else { return }
        if k == runningKey {
            runningJob?.done.append(done)
            return
        }
        var job = pending[k] ?? Job(url: url, done: [])
        job.done.append(done)
        if job.done.count > 4 { job.done.removeFirst() }   // 作り直された枠の分は要らない
        pending[k] = job
        order.removeAll { $0 == k }
        order.append(k)
        runNext()
    }

    private func runNext() {
        guard !stopped, runningKey == nil else { return }
        guard let root, let k = order.popLast(), let job = pending.removeValue(forKey: k) else {
            snapshotter.releaseSoon()
            return
        }
        runningKey = k
        runningJob = job
        snapshotter.snapshot(job.url, root: root) { [weak self] img in
            guard let self, !self.stopped else { return }
            let finished = self.runningJob
            self.runningKey = nil
            self.runningJob = nil
            if let img {
                self.memory.setObject(img, forKey: k as NSString)
                if let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                   let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: self.dir.appendingPathComponent(k + ".png"))
                }
            }
            finished?.done.forEach { $0(img) }
            self.runNext()
        }
    }

    /// 窓を閉じる時: 裏の窓を残すとアプリが終わらないので、すぐ止める
    func shutdown() {
        stopped = true
        pending = [:]
        order = []
        runningKey = nil
        runningJob = nil
        snapshotter.stop()
    }
}

/// 画面の外の WebView で HTML を 1 枚ずつ描いて撮る。使い終わったら捨てる（メモリを持ち続けない）
final class HTMLSnapshotter: NSObject, WKNavigationDelegate {
    private var web: WKWebView?
    private var window: NSWindow?
    private let scheme = LocalScheme()
    private var done: ((NSImage?) -> Void)?
    private var timeout: DispatchWorkItem?
    private var releaser: DispatchWorkItem?
    private var navigation: WKNavigation?
    private var gen = 0                    // 前の仕事の遅れた知らせを次の仕事に混ぜない
    static let viewSize = NSSize(width: 1280, height: 860)

    /// 中身が描かれるのを待つ（JS で組み立てるページ・CDN の読み込み・Web フォント）
    private static let settleScript = """
    const start = Date.now();
    while (Date.now() - start < 3000 && (document.body?.innerText || '').trim().length < 20) {
      await new Promise(r => setTimeout(r, 100));
    }
    try { await Promise.race([document.fonts.ready, new Promise(r => setTimeout(r, 1500))]); } catch (e) {}
    await new Promise(r => setTimeout(r, 300));
    return 1;
    """

    private func ensure() -> WKWebView {
        if let web { return web }
        let cfg = WKWebViewConfiguration()
        cfg.setURLSchemeHandler(scheme, forURLScheme: LocalScheme.scheme)
        cfg.preferences.inactiveSchedulingPolicy = .none     // 画面に出ていなくても JS を止めない
        // 画面の外の窓では requestAnimationFrame が回らず、canvas に描くページが白いまま写る。タイマーで代わりに回す（枠の中のページにも）
        cfg.userContentController.addUserScript(WKUserScript(
            source: "window.requestAnimationFrame = (f) => setTimeout(() => f(performance.now()), 16); window.cancelAnimationFrame = (id) => clearTimeout(id);",
            injectionTime: .atDocumentStart, forMainFrameOnly: false))
        let w = WKWebView(frame: NSRect(origin: .zero, size: Self.viewSize), configuration: cfg)
        w.navigationDelegate = self
        w.appearance = NSAppearance(named: .aqua)            // 縮小図はライトでそろえる
        let win = NSWindow(contentRect: NSRect(x: -6000, y: -6000, width: Self.viewSize.width, height: Self.viewSize.height),
                           styleMask: .borderless, backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.isExcludedFromWindowsMenu = true
        win.collectionBehavior = [.transient, .ignoresCycle]  // Mission Control などに出さない
        win.ignoresMouseEvents = true
        win.contentView = w
        win.orderBack(nil)
        web = w
        window = win
        return w
    }

    func snapshot(_ url: URL, root: URL, done: @escaping (NSImage?) -> Void) {
        releaser?.cancel()
        gen &+= 1
        let g = gen
        self.done = done
        let w = ensure()
        scheme.allowedRoot = root.path
        scheme.document = url.path
        guard let target = LocalScheme.url(for: url) else { finish(nil); return }
        let t = DispatchWorkItem { [weak self] in
            if self?.gen == g { self?.finish(nil) }     // 読めないページで止まらない
        }
        timeout = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: t)
        navigation = w.load(URLRequest(url: target))
    }

    func webView(_ webView: WKWebView, didFinish nav: WKNavigation!) {
        guard nav === navigation else { return }
        let g = gen
        webView.callAsyncJavaScript(Self.settleScript, in: nil, in: .defaultClient) { [weak self, weak webView] _ in
            guard let self, let webView, g == self.gen, self.done != nil else { return }
            let cfg = WKSnapshotConfiguration()
            cfg.snapshotWidth = 640
            webView.takeSnapshot(with: cfg) { img, _ in
                if g == self.gen { self.finish(img) }
            }
        }
    }

    func webView(_ webView: WKWebView, didFail nav: WKNavigation!, withError error: Error) {
        if nav === navigation { finish(nil) }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation nav: WKNavigation!, withError error: Error) {
        if nav === navigation { finish(nil) }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish(nil) }

    /// 縮小図を作る間は、読み込める種類だけ通す。クリック扱いの移動と保存は止める（ページが外のアプリを起動しないように）
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.shouldPerformDownload || action.navigationType == .linkActivated { decisionHandler(.cancel); return }
        let s = action.request.url?.scheme?.lowercased() ?? ""
        decisionHandler(LocalScheme.loadableSchemes.contains(s) ? .allow : .cancel)
    }

    private func finish(_ img: NSImage?) {
        timeout?.cancel()
        timeout = nil
        navigation = nil
        guard let d = done else { return }
        done = nil
        d(img)
    }

    /// しばらく頼まれなければ WebView を捨てる
    func releaseSoon() {
        guard web != nil else { return }
        releaser?.cancel()
        let r = DispatchWorkItem { [weak self] in self?.tearDown() }
        releaser = r
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: r)
    }

    func stop() {
        gen &+= 1
        timeout?.cancel()
        timeout = nil
        releaser?.cancel()
        done = nil
        navigation = nil
        tearDown()
    }

    private func tearDown() {
        web = nil
        window?.close()
        window = nil
    }
}

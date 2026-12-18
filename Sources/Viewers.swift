import AppKit
import WebKit
import PDFKit
import AVKit
import Quartz

/// ローカルのファイルを peek://local/<絶対パス> で WebView に渡す口。
/// Claude が作る HTML は文字コードの宣言を省くことが多いので、宣言がなければ UTF-8 として渡す（file:// だと文字化けする）。
/// 読めるのは表示中の文書と、見るフォルダ（外のファイルならその親フォルダ）の下だけ。隠しファイル（.env など）は渡さない。
final class LocalScheme: NSObject, WKURLSchemeHandler {
    static let scheme = "peek"
    /// ページの中で読み込み・移動してよい種類（それ以外はほかのアプリを起動しうるので止める）
    static let loadableSchemes: Set<String> = [scheme, "http", "https", "about", "data", "blob"]

    static func isLocal(_ url: URL) -> Bool { url.scheme == scheme && url.host == "local" }
    var allowedRoot = "/"
    var document = ""

    static func url(for file: URL, markdown: Bool = false) -> URL? {
        var c = URLComponents()
        c.scheme = scheme
        c.host = "local"
        c.path = file.path
        if markdown { c.query = "md" }
        return c.url
    }

    static func fileURL(_ url: URL) -> URL? {
        guard url.scheme == scheme else { return nil }
        return URL(fileURLWithPath: url.path)
    }

    /// ..・%2F・シンボリックリンクで外へ出られないよう、実際の場所に直してから比べる
    private static func real(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.realFileURL.path
    }

    private func allowed(_ path: String) -> Bool {
        if path == LocalScheme.real(document) { return true }
        let base = LocalScheme.real(allowedRoot)
        let root = base.hasSuffix("/") ? base : base + "/"
        guard path.hasPrefix(root) else { return false }
        for c in path.dropFirst(root.count).split(separator: "/") where c.utf8.first == UInt8(ascii: ".") && !Skip.hiddenAllowed.contains(String(c)) {
            return false
        }
        return true
    }

    private static let mimes: [String: String] = [
        "html": "text/html", "htm": "text/html", "js": "text/javascript", "mjs": "text/javascript", "css": "text/css",
        "json": "application/json", "svg": "image/svg+xml", "txt": "text/plain", "md": "text/plain", "csv": "text/csv",
        "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif", "webp": "image/webp",
        "woff": "font/woff", "woff2": "font/woff2", "ttf": "font/ttf", "otf": "font/otf", "pdf": "application/pdf",
        "mp4": "video/mp4", "mov": "video/quicktime", "mp3": "audio/mpeg", "wasm": "application/wasm",
    ]

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url, url.host == "local", let asked = LocalScheme.fileURL(url) else {
            task.didFailWithError(URLError(.badURL))
            return
        }
        let file = URL(fileURLWithPath: LocalScheme.real(asked.path))
        guard allowed(file.path), var data = try? Data(contentsOf: file) else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let ext = file.pathExtension.lowercased()
        var mime = LocalScheme.mimes[ext] ?? "application/octet-stream"
        var encoding: String? = mime.hasPrefix("text/") || mime == "application/json" || mime == "image/svg+xml" ? "utf-8" : nil
        if url.query == "md" {
            let text = TextLoader.load(file).text   // Shift_JIS もソース表示と同じに読む
            data = Data(Markdown.page(text, title: file.lastPathComponent).utf8)
            mime = "text/html"
            encoding = "utf-8"
        } else if mime == "text/html" {
            // 宣言があればそれに任せる（Shift_JIS の古いページなど）
            let head = String(decoding: data.prefix(2048), as: UTF8.self).lowercased()
            encoding = head.contains("charset") ? nil : "utf-8"
        }
        // HTTP の 200 として返す（状態の番号が無いと、ページの fetch が「失敗」と見て中身を読まない）
        let type = encoding.map { "\(mime); charset=\($0)" } ?? mime
        let ok = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                 headerFields: ["Content-Type": type, "Content-Length": String(data.count),
                                                "Cache-Control": "no-store"])   // 覚えさせない（書き換えた JS の部品が、開き直しても古いまま出た）
        task.didReceive(ok ?? URLResponse(url: url, mimeType: mime, expectedContentLength: data.count, textEncodingName: encoding))
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}

/// HTML・SVG・Markdown（整形後）を WebView で描く
final class WebViewer: NSView, WKNavigationDelegate, WKUIDelegate {
    let web: WKWebView
    var onOpenLocal: ((URL) -> Void)?
    private var restoreY: Double?
    private let scheme = LocalScheme()

    init() {
        let cfg = WKWebViewConfiguration()
        cfg.setURLSchemeHandler(scheme, forURLScheme: LocalScheme.scheme)
        web = WKWebView(frame: .zero, configuration: cfg)
        super.init(frame: .zero)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsMagnification = true
        web.isInspectable = true
        fill(web)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// readRoot: ページから読ませてよいフォルダ（CSS・JS・画像・JSON）
    /// scrollTo: リンク先から戻った時の、元の読んでいた位置
    func load(file: URL, readRoot: URL, markdown: Bool, keepScroll: Bool, scrollTo: Double? = nil) {
        guard let url = LocalScheme.url(for: file, markdown: markdown) else { return }
        scheme.allowedRoot = readRoot.path
        scheme.document = file.path
        let go = { _ = self.web.load(URLRequest(url: url)) }
        if let scrollTo {
            restoreY = scrollTo
            go()
        } else if keepScroll && web.url != nil {
            web.evaluateJavaScript("window.scrollY") { v, _ in
                self.restoreY = (v as? NSNumber)?.doubleValue
                go()
            }
        } else {
            restoreY = nil
            go()
        }
    }

    func currentScrollY(_ done: @escaping (Double?) -> Void) {
        web.evaluateJavaScript("window.scrollY") { v, _ in done((v as? NSNumber)?.doubleValue) }
    }

    /// 描画の別プロセスが落ちたら白いままにせず読み直す
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let y = restoreY {
            restoreY = nil
            webView.evaluateJavaScript("window.scrollTo(0, \(y))")
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // ページの「保存」（a の download・blob の画像など）は、ダウンロードのフォルダへ落とす
        if action.shouldPerformDownload { decisionHandler(.download); return }
        guard action.navigationType == .linkActivated, let url = action.request.url else {
            // クリック以外の移動（JS の location など）は読み込める種類だけ通す（ほかのアプリを勝手に起動させない）
            let s = action.request.url?.scheme?.lowercased() ?? ""
            decisionHandler(LocalScheme.loadableSchemes.contains(s) ? .allow : .cancel)
            return
        }
        if LocalScheme.isLocal(url) || url.isFileURL {
            if let cur = webView.url, cur.path == url.path { decisionHandler(.allow); return }   // 同じページの中の移動
            onOpenLocal?(URL(fileURLWithPath: url.path))
        } else if WebViewer.externalSchemes.contains(url.scheme?.lowercased() ?? "") {
            NSWorkspace.shared.open(url)
        }
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url {
            if LocalScheme.isLocal(url) || url.isFileURL {
                onOpenLocal?(URL(fileURLWithPath: url.path))
            } else if WebViewer.externalSchemes.contains(url.scheme?.lowercased() ?? "") {
                NSWorkspace.shared.open(url)
            }
        }
        return nil
    }

    func zoom(_ step: Int) {
        web.pageZoom = step == 0 ? 1 : min(4, max(0.3, web.pageZoom + CGFloat(step) * 0.1))
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    private var saved: [ObjectIdentifier: URL] = [:]

    /// ページのリンクから外のアプリへ渡してよい種類（ほかのアプリの URL スキームは呼ばない）
    static let externalSchemes: Set<String> = ["http", "https", "mailto"]
}

/// ページからの保存。ダウンロードのフォルダへ、同じ名前があれば「名前 2.png」のように番号を付けて置く
extension WebViewer: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {
        let fm = FileManager.default
        guard let dir = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first else { completionHandler(nil); return }
        // 区切り・制御文字・先頭の . を除く（隠しファイルや .. にしない）
        var name = String(suggestedFilename.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
            .unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
        while name.utf8.first == UInt8(ascii: ".") { name.removeFirst() }
        if name.isEmpty { name = "download" }
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var dest = dir.appendingPathComponent(name)
        var n = 2
        while fm.fileExists(atPath: dest.path) {
            dest = dir.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        saved[ObjectIdentifier(download)] = dest
        completionHandler(dest)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let dest = saved.removeValue(forKey: ObjectIdentifier(download)) else { return }
        // Dock のダウンロードの束を弾ませる（保存された合図）
        DistributedNotificationCenter.default().post(name: Notification.Name("com.apple.DownloadFileFinished"), object: dest.path)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        saved.removeValue(forKey: ObjectIdentifier(download))
    }
}

/// PDF: 左に頁の縮小一覧、右に頁を縦に続けて
final class PDFViewer: NSView {
    let pdf = PDFView()
    private let thumbs = PDFThumbnailView()
    var onPage: ((Int, Int) -> Void)?

    init() {
        super.init(frame: .zero)
        pdf.autoScales = true
        pdf.displayMode = .singlePageContinuous
        pdf.displaysPageBreaks = true
        pdf.backgroundColor = .underPageBackgroundColor
        thumbs.pdfView = pdf
        thumbs.thumbnailSize = NSSize(width: 84, height: 112)
        thumbs.maximumNumberOfColumns = 1
        thumbs.backgroundColor = .windowBackgroundColor
        let line = separator()
        for v in [thumbs, line, pdf] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        NSLayoutConstraint.activate([
            thumbs.leadingAnchor.constraint(equalTo: leadingAnchor),
            thumbs.topAnchor.constraint(equalTo: topAnchor),
            thumbs.bottomAnchor.constraint(equalTo: bottomAnchor),
            thumbs.widthAnchor.constraint(equalToConstant: 116),
            line.leadingAnchor.constraint(equalTo: thumbs.trailingAnchor),
            line.topAnchor.constraint(equalTo: topAnchor),
            line.bottomAnchor.constraint(equalTo: bottomAnchor),
            line.widthAnchor.constraint(equalToConstant: 1),
            pdf.leadingAnchor.constraint(equalTo: line.trailingAnchor),
            pdf.trailingAnchor.constraint(equalTo: trailingAnchor),
            pdf.topAnchor.constraint(equalTo: topAnchor),
            pdf.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(pageChanged), name: .PDFViewPageChanged, object: pdf)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// 頁数を返す（開けなければ nil）
    func load(_ url: URL, keepPage: Bool) -> Int? {
        var keep: Int?
        if keepPage, let doc = pdf.document, let p = pdf.currentPage { keep = doc.index(for: p) }
        guard let doc = PDFDocument(url: url) else { return nil }
        pdf.document = doc
        pdf.autoScales = true
        // 窓の大きさが決まる前に入れると途中の頁から始まることがあるので、並べ終わってからも合わせ直す
        let target = keep.map { min($0, doc.pageCount - 1) } ?? 0
        if doc.pageCount > 0, let p = doc.page(at: target) {
            pdf.go(to: p)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.pdf.document === doc else { return }
                self.pdf.layoutDocumentView()
                self.pdf.go(to: p)
            }
        }
        pageChanged()
        return doc.pageCount
    }

    @objc private func pageChanged() {
        guard let d = pdf.document, let p = pdf.currentPage else { return }
        onPage?(d.index(for: p) + 1, d.pageCount)
    }

    func go(page n: Int) {
        guard let d = pdf.document, d.pageCount > 0, let p = d.page(at: min(max(n, 1), d.pageCount) - 1) else { return }
        pdf.go(to: p)
    }

    func zoom(_ step: Int) {
        if step == 0 { pdf.autoScales = true } else if step > 0 { pdf.zoomIn(nil) } else { pdf.zoomOut(nil) }
    }
}

/// 小さい画像は真ん中に置く
final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var r = super.constrainBoundsRect(proposedBounds)
        guard let doc = documentView else { return r }
        if doc.frame.width < r.width { r.origin.x = (doc.frame.width - r.width) / 2 }
        if doc.frame.height < r.height { r.origin.y = (doc.frame.height - r.height) / 2 }
        return r
    }
}

/// 画像: 窓に合わせて表示、ピンチ・⌘＋−で拡大縮小
final class ImageViewer: NSView {
    private let scroll = NSScrollView()
    private let imageView = NSImageView()
    private var fit = true

    init() {
        super.init(frame: .zero)
        scroll.contentView = CenteringClipView()
        scroll.allowsMagnification = true
        scroll.minMagnification = 0.02
        scroll.maxMagnification = 16
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.backgroundColor = .underPageBackgroundColor
        scroll.drawsBackground = true
        imageView.imageScaling = .scaleAxesIndependently
        imageView.animates = true
        scroll.documentView = imageView
        fill(scroll)
        NotificationCenter.default.addObserver(self, selector: #selector(userMagnified), name: NSScrollView.didEndLiveMagnifyNotification, object: scroll)
    }

    // 中のスクロールの大きさが決まってから合わせる（窓の大きさを変えた時も）
    override func layout() {
        super.layout()
        if fit { fitNow() }
    }

    required init?(coder: NSCoder) { fatalError() }

    /// 画素の大きさを返す（開けなければ nil）
    func load(_ url: URL, keepZoom: Bool) -> (Int, Int)? {
        guard let img = NSImage(contentsOf: url), img.size.width > 0 else { return nil }
        imageView.image = img
        imageView.frame = NSRect(origin: .zero, size: img.size)
        if !keepZoom { fit = true }
        if fit { fitNow() }
        let rep = img.representations.first
        return (rep?.pixelsWide ?? Int(img.size.width), rep?.pixelsHigh ?? Int(img.size.height))
    }

    @objc private func userMagnified() { fit = false }

    private func fitNow() {
        guard let img = imageView.image, img.size.width > 0, img.size.height > 0 else { return }
        let avail = scroll.contentSize
        guard avail.width > 0, avail.height > 0 else { return }
        scroll.magnification = min(1, min(avail.width / img.size.width, avail.height / img.size.height))
    }

    func zoom(_ step: Int) {
        if step == 0 { fit = true; fitNow(); return }
        fit = false
        let m = scroll.magnification * (step > 0 ? 1.25 : 0.8)
        let c = NSPoint(x: scroll.contentView.bounds.midX, y: scroll.contentView.bounds.midY)
        scroll.setMagnification(m, centeredAt: c)
    }
}

final class MediaViewer: NSView {
    private let playerView = AVPlayerView()

    init() {
        super.init(frame: .zero)
        playerView.controlsStyle = .inline
        playerView.showsFullScreenToggleButton = true
        fill(playerView)
    }

    required init?(coder: NSCoder) { fatalError() }

    func load(_ url: URL) { playerView.player = AVPlayer(url: url) }

    func stop() {
        playerView.player?.pause()
        playerView.player = nil
    }
}

/// Office・Keynote などは macOS のクイックルックに任せる
final class QuickLookViewer: NSView {
    private let ql: QLPreviewView

    init() {
        ql = QLPreviewView(frame: .zero, style: .normal)
        super.init(frame: .zero)
        ql.shouldCloseWithWindow = false
        fill(ql)
    }

    required init?(coder: NSCoder) { fatalError() }

    func load(_ url: URL) {
        ql.previewItem = url as NSURL
        ql.refreshPreviewItem()
    }

    func stop() { ql.previewItem = nil }
}

/// 中央に一言だけ出す（空・フォルダ・見つからない）
final class MessageViewer: NSView {
    private let title = makeLabel("", size: 15, weight: .medium, color: .secondaryLabelColor)
    private let detail = makeLabel("", size: 12, color: .tertiaryLabelColor)

    init() {
        super.init(frame: .zero)
        title.alignment = .center
        detail.alignment = .center
        detail.lineBreakMode = .byTruncatingMiddle
        addSubview(title)
        addSubview(detail)
        NSLayoutConstraint.activate([
            title.centerXAnchor.constraint(equalTo: centerXAnchor),
            title.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -12),
            title.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -48),
            detail.centerXAnchor.constraint(equalTo: centerXAnchor),
            detail.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 8),
            detail.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -48),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func set(_ t: String, _ d: String = "") {
        title.stringValue = t
        detail.stringValue = d
    }
}

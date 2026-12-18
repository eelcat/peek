import AppKit
import UniformTypeIdentifiers

let defaults = UserDefaults.standard

/// 「資料」の場所（人によって違うので設定で替えられる）。`defaults write io.github.eelcat.peek <鍵> …`
enum Places {
    /// ノートのフォルダ（見るフォルダからの相対）。中の projects/README.md・decisions/・research/ を読む
    static var notesDir: String {
        let s = (defaults.string(forKey: "notesDir") ?? "vault").trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        return s.isEmpty ? "vault" : s
    }
    /// 「図・見本」に並べる HTML の名前の終わり
    static var figureSuffixes: [String] {
        let a = (defaults.stringArray(forKey: "figureSuffixes") ?? []).map { $0.lowercased() }.filter { !$0.isEmpty }
        return a.isEmpty ? [".artifact.html"] : a
    }
    /// 「ノート」に並べる、フォルダ直下の説明のファイル（AI エージェントごとの物も）
    static let guideFiles = ["README.md", "AGENTS.md", "CLAUDE.md", "GEMINI.md"]
}

extension NSView {
    /// 子のビューを四辺いっぱいに置く
    func fill(_ v: NSView, insets: NSEdgeInsets = NSEdgeInsets()) {
        v.translatesAutoresizingMaskIntoConstraints = false
        addSubview(v)
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: leadingAnchor, constant: insets.left),
            v.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -insets.right),
            v.topAnchor.constraint(equalTo: topAnchor, constant: insets.top),
            v.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -insets.bottom),
        ])
    }
}

extension String {
    /// 濁点などを合成済みにそろえる（ファイル名は分解形のことがある）
    var nfc: String { precomposedStringWithCanonicalMapping }
}

extension URL {
    /// シンボリックリンクを解いた実際の場所。/tmp → /private/tmp のように、フォルダの列挙や FSEvents が返す形にそろえる
    /// （resolvingSymlinksInPath は /private を外してしまい、列挙の結果と前方一致しなくなる）
    var realFileURL: URL {
        guard let p = realpath(path, nil) else { return standardizedFileURL }
        defer { free(p) }
        return URL(fileURLWithPath: String(cString: p))
    }
}

func makeLabel(_ s: String = "", size: CGFloat = 13, weight: NSFont.Weight = .regular, color: NSColor = .labelColor) -> NSTextField {
    let f = NSTextField(labelWithString: s)
    f.font = .systemFont(ofSize: size, weight: weight)
    f.textColor = color
    f.lineBreakMode = .byTruncatingTail
    f.translatesAutoresizingMaskIntoConstraints = false
    f.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return f
}

func separator() -> NSBox {
    let b = NSBox()
    b.boxType = .separator
    b.translatesAutoresizingMaskIntoConstraints = false
    return b
}

enum Fmt {
    private static func df(_ f: String) -> DateFormatter {
        let d = DateFormatter()
        d.locale = Locale(identifier: "ja_JP")
        d.dateFormat = f
        return d
    }
    private static let hm = df("H:mm"), md = df("M月d日"), ymd = df("yyyy年M月d日")
    private static let mdw = df("M月d日（E）"), ymdw = df("yyyy年M月d日（E）")

    /// 「3 分前」「昨日 22:10」など
    static func when(_ d: Date) -> String {
        let s = Date().timeIntervalSince(d)
        let cal = Calendar.current
        if s < 60 { return "たった今" }
        if s < 3600 { return "\(Int(s / 60)) 分前" }
        if cal.isDateInToday(d) { return "\(Int(s / 3600)) 時間前" }
        if cal.isDateInYesterday(d) { return "昨日 " + hm.string(from: d) }
        if cal.isDate(d, equalTo: Date(), toGranularity: .year) { return md.string(from: d) + " " + hm.string(from: d) }
        return ymd.string(from: d)
    }

    /// 一覧の日付の見出し
    static func day(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "今日" }
        if cal.isDateInYesterday(d) { return "昨日" }
        return cal.isDate(d, equalTo: Date(), toGranularity: .year) ? mdw.string(from: d) : ymdw.string(from: d)
    }

    /// 「11月8日」（今年）・「2025年3月2日」
    static func dayShort(_ d: Date) -> String {
        Calendar.current.isDate(d, equalTo: Date(), toGranularity: .year) ? md.string(from: d) : ymd.string(from: d)
    }

    /// 一覧の月の小見出し「11月」・「2025年12月」
    static func month(_ d: Date) -> String {
        Calendar.current.isDate(d, equalTo: Date(), toGranularity: .year) ? mo.string(from: d) : ymo.string(from: d)
    }
    private static let mo = df("M月"), ymo = df("yyyy年M月")

    static func size(_ n: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file) }
}

enum Icons {
    private static var cache: [String: NSImage] = [:]
    static func file(_ name: String) -> NSImage {
        let ext = (name as NSString).pathExtension.lowercased()
        if let i = cache[ext] { return i }
        let type = UTType(filenameExtension: ext) ?? .data
        let img = (NSWorkspace.shared.icon(for: type).copy() as? NSImage) ?? NSImage()
        img.size = NSSize(width: 16, height: 16)
        cache[ext] = img
        return img
    }
    static let folder: NSImage = {
        let img = (NSWorkspace.shared.icon(for: .folder).copy() as? NSImage) ?? NSImage()
        img.size = NSSize(width: 16, height: 16)
        return img
    }()
}

/// 表示中のファイルの変化を見張る（書き換え・置き換え・削除）
final class FileWatcher {
    private let path: String
    private let onChange: () -> Void
    private var source: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?
    private var retries = 0

    init(path: String, onChange: @escaping () -> Void) {
        self.path = path
        self.onChange = onChange
        arm()
    }

    private func arm() {
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else {
            // 置き換えや作り直しの途中で消えていることがあるので、待って付け直す（最初は早く・だんだん間を空けて約 2 分まで）
            if retries < 40 {
                retries += 1
                let wait = min(5.0, 0.25 * Double(retries))
                DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.arm() }
            }
            return
        }
        if retries > 0 && retries < 99 { fire() }   // 消えていたファイルが現れた
        retries = 0
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename], queue: .main)
        src.setEventHandler { [weak self, weak src] in
            guard let self, let src else { return }
            let ev = src.data
            if ev.contains(.delete) || ev.contains(.rename) {
                src.cancel()
                self.source = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.arm() }
            }
            self.fire()
        }
        src.setCancelHandler { close(fd) }
        source = src
        src.resume()
    }

    private func fire() {
        pending?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.onChange() }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: w)
    }

    func cancel() {
        pending?.cancel()
        source?.cancel()
        source = nil
        retries = 99
    }

    deinit { cancel() }
}
